import COSDI
import Foundation
import OSDIContracts
import OSDIRuntime
import Testing

/// Exercises every optional OSDI 0.4 item through one fixture whose values have a closed form.
@Suite(.serialized, .timeLimit(.minutes(2)))
struct OSDICapabilityTests {
    private struct Point: Equatable {
        var f: [Double] = [], q: [Double] = [], conductances: [Double] = [], capacitances: [Double] = [], next: [Double] = []
        var noise: [Double] = [], limitF: [Double] = [], limitQ: [Double] = []
        var outcomes: OSDIEvaluationOutcomes = []
    }

    private func copy(_ span: borrowing Span<Double>) -> [Double] {
        var values: [Double] = []
        for index in 0..<span.count { values.append(span[index]) }
        return values
    }

    /// Prepares one capability model and closes it and its library after `body`.
    private func withModel(_ name: String = "capability", limitFunctions: [OSDILimitFunction] = [],
                           parameters: [OSDIParameterAssignment] = [], suppliesDelayHistory: Bool = true,
                           _ body: (inout OSDIPreparedModel, OSDILibrary) throws -> Void) async throws {
        let library = try await load(name, limitFunctions: limitFunctions)
        do {
            var model = try library.makeModel(descriptorIndex: 0,
                options: options(parameters, suppliesDelayHistory: suppliesDelayHistory))
            let result = Result { try body(&model, library) }
            model.close()
            try result.get()
        } catch {
            try library.close()
            throw error
        }
        try library.close()
    }

    private func load(_ name: String, limitFunctions: [OSDILimitFunction] = []) async throws -> OSDILibrary {
        let fixtures = try await ProtocolFixtureCache.shared.fixtures()
        let path = try #require(fixtures.protocolLibraries[name]).path
        return try await EvaluationArtifact(path, limitFunctions: limitFunctions).load()
    }

    private func options(_ parameters: [OSDIParameterAssignment] = [],
                         suppliesDelayHistory: Bool = true) throws -> OSDIPreparationOptions {
        try OSDIPreparationOptions(parameters: parameters, simulationParameters: [],
                temperatureKelvin: 300, connectedTerminalCount: 2, limits: EvaluationFixtureRequest.limits(), suppliesDelayHistory: suppliesDelayHistory)
    }

    private func evaluate(_ model: inout OSDIPreparedModel, _ context: OSDIEvaluationContext,
                          _ x: [Double], previous: [Double] = [0]) throws -> Point {
        try model.evaluate(context, unknowns: x.span,
                                                previousState: previous.span) { view in
            Point(f: copy(view.f), q: copy(view.q), conductances: copy(view.conductances), capacitances: copy(view.capacitances), next: copy(view.nextState),
                  noise: copy(view.noiseDensities), limitF: copy(view.resistiveLimitingCorrections),
                  limitQ: copy(view.reactiveLimitingCorrections), outcomes: view.outcomes)
        }
    }

    private func evaluate(_ model: inout OSDIPreparedModel, _ x: [Double], previous: [Double] = [0]) throws -> Point {
        try evaluate(&model, .dc, x, previous: previous)
    }

    private func expectNative(_ code: Int32, containing text: String = "", _ body: () throws -> Void) throws {
        do { try body(); Issue.record("Expected native issue \(code)") } catch let error as OSDIError {
            guard case .native(let issue) = error else { throw error }
            #expect(issue.code == code)
            #expect(text.isEmpty || issue.detail.contains(text), "\(issue.detail)")
        }
    }

    // MARK: Interface

    @Test func jacobianEntriesHoldEveryNonzeroPosition() async throws {
        try await withModel { model, _ in
            let x = [0.5, 0.1, 0.3], base = try evaluate(&model, x)
            #expect(model.jacobianEntries.map { [$0.equationNodeIndex, $0.unknownNodeIndex] } == [[0, 0], [0, 1], [0, 2], [1, 0], [1, 1]])
            // Two contributions share the position (0, 0).
            #expect(base.conductances == [2, -2, 1, -2, 2] && base.capacitances == [3, 0, 0, 0, 0])
            // An independent difference of the residuals finds the same positions, and no other one.
            let matrix = try model.evaluate(.dc, unknowns: x.span, previousState: [0.0].span) { [positions = JacobianPositions(model)] in
                positions.matrix($0.conductances)
            }
            for column in 0..<3 {
                var low = x, high = x
                low[column] -= 0.25; high[column] += 0.25
                let lower = try evaluate(&model, low).f, upper = try evaluate(&model, high).f
                for row in 0..<3 { #expect(abs((upper[row] - lower[row]) / 0.5 - matrix[row * 3 + column]) < 1e-12) }
            }
        }
    }

    @Test func anErrorOfTheReaderReachesTheCaller() async throws {
        try await withModel { model, _ in
            let x = [0.5, 0.1, 0.3], previous = [0.0], before = try evaluate(&model, x)
            var isUnchanged = false
            do throws(OSDIError) {
                // The evaluation itself never throws this error.
                try model.evaluate(.dc, unknowns: x.span, previousState: previous.span) { _ throws(OSDIError) in throw .cancelled }
                Issue.record("The error of the reader was lost")
            } catch { if case .cancelled = error { isUnchanged = true } }
            #expect(isUnchanged)
            #expect(try evaluate(&model, x) == before)
        }
    }

    // MARK: Operating point

    @Test func operatingPointValuesMatchTheirMetadata() async throws {
        try await withModel { model, _ in
            #expect(model.operatingPointMetadata.map(\.names) ==
                    [["gm", "transconductance"], ["region"], ["label"], ["vector"], ["undefined"]])
            #expect(model.operatingPointMetadata.map(\.arrayLength) == [0, 0, 0, 2, 0])
            #expect(model.operatingPointMetadata[0].units == "S")
            #expect(model.operatingPointMetadata[0].description == "Slope")
            let context = try OSDIEvaluationContext(mode: .dc, timeSeconds: 0, includesOperatingPoint: true)
            let x = [2.0, 0.5, 0], previous = [0.0]
            let values = try model.evaluate(context, unknowns: x.span, previousState: previous.span) { view throws(OSDIError) in
                try (0..<4).map { index throws(OSDIError) in try view.operatingPointValue(at: index) }
            }
            #expect(values == [.real(2), .integer(1), .string("second"), .realArray([1.5, 1.5])])
        }
    }

    @Test func operatingPointReadsNeedARequest() async throws {
        try await withModel { model, _ in
            let x = [2.0, 0.5, 0], previous = [0.0]
            let requested = try OSDIEvaluationContext(mode: .dc, timeSeconds: 0, includesOperatingPoint: true)
            // A read after an earlier request must not return the old value.
            _ = try evaluate(&model, requested, x)
            try expectNative(24) {
                _ = try model.evaluate(.dc, unknowns: x.span,
                    previousState: previous.span) { view throws(OSDIError) in try view.operatingPointValue(at: 0) }
            }
        }
    }

    @Test func nonfiniteOperatingPointValueDoesNotFailTheEvaluation() async throws {
        try await withModel { model, _ in
            let context = try OSDIEvaluationContext(mode: .dc, timeSeconds: 0, includesOperatingPoint: true)
            let x = [2.0, 0.5, 0], previous = [0.0]
            let value = try model.evaluate(context, unknowns: x.span, previousState: previous.span) { view throws(OSDIError) in
                try view.operatingPointValue(at: 4)
            }
            guard case .real(let number) = value else { Issue.record("Expected a real value"); return }
            #expect(number.isNaN)
        }
    }

    // MARK: Limiting

    @Test func limitingStatesReachTheModel() async throws {
        try await withModel(limitFunctions: OSDILimitFunction.spice3()) { model, _ in
            let x = [1.0, 0, 0], v = 1.0, old = 0.7
            let plain = try evaluate(&model, x, previous: [old])
            #expect(plain.next == [v]); #expect(plain.limitF.isEmpty && plain.limitQ.isEmpty)
            #expect(plain.outcomes == [])
            let start = try evaluate(&model, .init(mode: .dc, timeSeconds: 0, limiting: .initializing), x, previous: [old])
            #expect(start.next == [0.6]); #expect(start.outcomes == [.limited])
            let limited = try evaluate(&model, .init(mode: .dc, timeSeconds: 0, limiting: .enabled), x, previous: [old])
            // The C function can fuse a multiplication and an addition, so the last bit can differ.
            let expected = limited.next[0]
            #expect(abs(expected - (old + 0.025 * log(1 + (v - old) / 0.025))) < 1e-15); #expect(limited.outcomes == [.limited])
            // J * (limited - v), where dF/dv = 2 and dQ/dv = 3.
            #expect(limited.limitF == [2 * (expected - v), -2 * (expected - v), 0])
            #expect(limited.limitQ == [3 * (expected - v), 0, 0])
            for node in 0..<2 {
                #expect(abs(limited.f[node] - limited.limitF[node] - plain.f[node]) < 1e-12)
                #expect(abs(limited.q[node] - limited.limitQ[node] - plain.q[node]) < 1e-12)
            }
            // A small change stays unlimited, and its corrections are zero.
            let small = try evaluate(&model, .init(mode: .dc, timeSeconds: 0, limiting: .enabled), x, previous: [0.99])
            #expect(small.outcomes == [] && small.limitF == [0, 0, 0] && small.next == [v])
        }
    }

    @Test func standardLimitFunctionsFollowSPICE3F5() throws {
        let functions = try OSDILimitFunction.spice3()
        #expect(functions.map(\.name) == ["pnjlim", "fetlim", "limvds"])
        #expect(functions.map(\.argumentCount) == [2, 1, 0])
        typealias Three = @convention(c) (Bool, UnsafeMutablePointer<Bool>, Double, Double, Double, Double) -> Double
        typealias Two = @convention(c) (Bool, UnsafeMutablePointer<Bool>, Double, Double, Double) -> Double
        typealias One = @convention(c) (Bool, UnsafeMutablePointer<Bool>, Double, Double) -> Double
        var count: UInt32 = 0
        let native = try #require(cs_osdi_spice3_limit_functions(&count))
        try #require(count == 3)
        // The table order equals the names that were checked above.
        let pnjlim = unsafeBitCast(try #require(native[0].address), to: Three.self)
        let fetlim = unsafeBitCast(try #require(native[1].address), to: Two.self)
        let limvds = unsafeBitCast(try #require(native[2].address), to: One.self)
        var limited = false
        // (new, old, expected, limited) with vt = 0.025, vcrit = 0.6.
        for (new, old, expected, flag) in [
            (0.5, 0.0, 0.5, false), (0.61, 0.6, 0.61, false),
            (1.0, 0.7, 0.7 + 0.025 * log(1 + 0.3 / 0.025), true),
            (0.8, 5.0, 0.6, true), (2.0, -1.0, 0.025 * log(2 / 0.025), true)] {
            #expect(abs(pnjlim(false, &limited, new, old, 0.025, 0.6) - expected) < 1e-15); #expect(limited == flag)
        }
        // Threshold 1: the branches of DEVfetlim in the order off, triode edge and saturation.
        for (new, old, expected, flag) in [
            (1.2, 0.0, 1.2, false), (3.0, 0.0, 1.5, true), (-9.0, 0.0, -4.0, true),
            (9.0, 2.0, 5.0, true), (-3.0, 2.0, 0.5, true), (2.5, 2.0, 2.5, false),
            (30.0, 5.0, 15.0, true), (4.6, 12.0, 4.6, false), (1.0, 5.0, 3.0, true), (4.8, 20.0, 4.8, false)] {
            let value = fetlim(false, &limited, new, old, 1)
            #expect(value == expected, "fetlim(\(new), \(old))"); #expect(limited == flag)
        }
        for (new, old, expected, flag) in [
            (3.0, 1.0, 3.0, false), (9.0, 1.0, 4.0, true), (-2.0, 1.0, -0.5, true),
            (99.0, 4.0, 14.0, true), (1.0, 4.0, 2.0, true), (3.6, 4.0, 3.6, false)] {
            #expect(limvds(false, &limited, new, old) == expected, "limvds(\(new), \(old))"); #expect(limited == flag)
        }
        #expect(pnjlim(true, &limited, 9, 9, 0.025, 0.6) == 0.6 && limited)
        #expect(fetlim(true, &limited, 9, 9, 1) == 1.1 && limited)
        #expect(limvds(true, &limited, 9, 9) == 0.1 && limited)
    }

    @Test func missingLimitFunctionIsNamed() async throws {
        let others = try OSDILimitFunction.spice3().filter { $0.name != "pnjlim" }
        do {
            let library = try await load("capability", limitFunctions: others)
            try library.close(); Issue.record("A missing limit function was accepted")
        } catch let error as OSDIError {
            guard case .native(let issue) = error else { throw error }
            #expect(issue.code == 22 && issue.detail.contains("pnjlim") && issue.detail.contains("2"))
        }
    }

    @Test func limitingWithoutFunctionsIsRefused() async throws {
        try await withModel { model, library in
            let required = try OSDILimitFunctionInfo(name: "pnjlim", argumentCount: 2)
            #expect(library.limitFunctions == [required])
            for request in [OSDILimitingRequest.initializing, .enabled] {
                try expectNative(22) { _ = try evaluate(&model, .init(mode: .dc, timeSeconds: 0, limiting: request), [1, 0, 0]) }
            }
            // The refusal leaves the model usable.
            let point1 = try evaluate(&model, [1, 0, 0])
            #expect(point1.next == [1])
        }
        // A model without a limit table accepts the request, because it has nothing to limit.
        let library = try await load("state")
        var model = try library.makeModel(descriptorIndex: 0,
            options: OSDIPreparationOptions(parameters: [], simulationParameters: [],
                temperatureKelvin: 300, connectedTerminalCount: 1, limits: EvaluationFixtureRequest.limits()))
        let result = Result { try evaluate(&model, .init(mode: .dc, timeSeconds: 0, limiting: .enabled), [3], previous: [2, 7]) }
        model.close(); try library.close()
        #expect(try result.get().limitF == [0])
    }

    @Test func limitedValuesAreAnOutcomeWhileLimitingIsDisabled() async throws {
        let library = try await load("limiting")
        var model = try library.makeModel(descriptorIndex: 0,
            options: OSDIPreparationOptions(parameters: [], simulationParameters: [],
                temperatureKelvin: 300, connectedTerminalCount: 1, limits: EvaluationFixtureRequest.limits()))
        let result = Result { try evaluate(&model, [3], previous: [2, 7]) }
        model.close(); try library.close()
        #expect(try result.get().outcomes == [.limited])
        #expect(try result.get().f == [5])
    }

    // MARK: Arrays

    @Test func arrayParametersAreAssignedAndReadCompletely() async throws {
        let assigned: [(String, OSDIParameterScope, OSDIParameterValue)] = [
            ("widths", .instance, .realArray([0.25, 0.5])), ("shift", .model, .realArray([1, 2, 3])),
            ("counts", .model, .integerArray([4, 5])), ("labels", .model, .stringArray(["left", "日本"]))]
        let parameters = try assigned.map { try OSDIParameterAssignment(name: $0.0, scope: $0.1, value: $0.2) }
        try await withModel(parameters: parameters) { model, _ in
            for (index, (_, scope, value)) in assigned.enumerated() {
                let resolved = try #require(model.resolvedParameters.first { $0.parameter.index == index && $0.scope == scope })
                #expect(resolved.value == value)
            }
            // offsets[2] + counts[1] + widths[1] enter the residual, so the last elements arrived.
            let point2 = try evaluate(&model, [0, 0, 0])
            #expect(point2.f[0] == 3 + 5 + 0.5)
            let context = try OSDIEvaluationContext(mode: .dc, timeSeconds: 0, includesOperatingPoint: true)
            let x = [0.0, 0, 0], previous = [0.0]
            let label = try model.evaluate(context, unknowns: x.span,
                previousState: previous.span) { view throws(OSDIError) in try view.operatingPointValue(at: 2) }
            #expect(label == .string("日本"))
        }
    }

    @Test func mismatchedArraysAreRefused() async throws {
        for (name, value) in [("widths", OSDIParameterValue.realArray([1])), ("widths", .realArray([1, 2, 3])),
                              ("widths", .real(1)), ("widths", .integerArray([1, 2])), ("counts", .realArray([1, 2]))] {
            let parameter = try OSDIParameterAssignment(name: name, scope: .model, value: value)
            await #expect(throws: OSDIError.self, "\(name) = \(value)") {
                try await withModel(parameters: [parameter]) { _, _ in }
            }
        }
        #expect(throws: OSDIContractError.self) {
            try OSDIParameterAssignment(name: "widths", scope: .model, value: .realArray([]))
        }
        #expect(throws: OSDIContractError.self) {
            try OSDIParameterAssignment(name: "widths", scope: .model, value: .realArray([1, .nan]))
        }
    }

    // MARK: Delay

    @Test func delaysNameTheirNodes() async throws {
        try await withModel { model, _ in
            let delay = try #require(model.topology.delays.first)
            #expect(model.topology.delays.count == 1)
            let input = try OSDIModelInput(positiveNodeIndex: 0, negativeNodeIndex: 1)
            #expect(delay.input == input)
            #expect(delay.outputNodeIndex == 2 && delay.hasMaximumDelay)
            #expect(!model.jacobianEntries.contains { $0.equationNodeIndex == delay.outputNodeIndex })
            let x = [2.0, 0.5, 0], previous = [0.0]
            let value = try model.evaluate(.dc, unknowns: x.span,
                previousState: previous.span) { view throws(OSDIError) in try view.delay(at: 0) }
            #expect(value == OSDIDelayValue(delaySeconds: 1e-9 * 2.5, maximumDelaySeconds: 5e-9))
        }
    }

    @Test func delayObligationsAreEnforced() async throws {
        do {
            try await withModel(suppliesDelayHistory: false) { _, _ in }
            Issue.record("A model with delays was prepared without delay history")
        } catch let error as OSDIError {
            guard case .native(let issue) = error else { throw error }
            #expect(issue.code == 25)
        }
        try await withModel("negative_delay") { model, _ in
            try expectNative(19) { _ = try evaluate(&model, [1, 0, 0]) }
        }
    }

    /// The values are tested in groups of eight, so nine positions cover a group and its rest.
    @Test func everyNonfiniteJacobianPositionIsRefused() async throws {
        try await withModel("nonfinite_jacobian") { model, _ in
            let count = model.jacobianEntries.count
            #expect(count == 9)
            for position in 1...count {
                for selected in [position, position + 10] {
                    for sign in [1.0, -1.0] {
                        try expectNative(19, containing: "Jacobian") { _ = try evaluate(&model, [1, 0, sign * Double(selected)]) }
                    }
                }
            }
            // Finite values near the largest number are accepted after the refusals.
            let accepted = try evaluate(&model, [1, 0, 0])
            #expect(accepted.f[0] == 2)
        }
    }

    // MARK: Simulation control

    @Test func inputFailuresNeverInheritOutcomes() async throws {
        try await withModel { model, _ in
            for voltage in [11.0, -11.0] {
                let prior = try evaluate(&model, [voltage, 0, 0])
                #expect(!prior.outcomes.isEmpty)
                for invalidState in [false, true] {
                    _ = try evaluate(&model, [voltage, 0, 0])
                    let x: [Double] = [invalidState ? 1.0 : .nan, 0, 0]
                    let state = [invalidState ? Double.infinity : 0]
                    do throws(OSDIError) {
                        _ = try model.evaluate(.dc, unknowns: x.span, previousState: state.span) { _ in
                            Issue.record("Invalid input reached the reader")
                        }
                        Issue.record("Invalid input was accepted")
                    } catch {
                        guard case .native(let issue) = error else { throw error }
                        #expect(issue.code == 18 && issue.modelFlags == 0)
                    }
                }
                let recovered = try evaluate(&model, [1, 0, 0])
                #expect(recovered.outcomes.isEmpty && recovered.f[0] == 2)
            }
        }
    }

    @Test func finishAndStopKeepTheResult() async throws {
        try await withModel { model, _ in
            let finish = try evaluate(&model, [11, 0, 0]), stop = try evaluate(&model, [-11, 0, 0])
            #expect(finish.outcomes == [.finishRequested] && finish.f[0] == 22)
            #expect(stop.outcomes == [.stopRequested] && stop.f[0] == -22)
            #expect(model.setupOutcomes == [])
        }
        try await withModel("setup_finish") { model, _ in
            #expect(model.setupOutcomes == [.finishRequested])
            let point3 = try evaluate(&model, [1, 0, 0])
            #expect(point3.f[0] == 2)
        }
    }

    @Test func nodesetReachesTheModel() async throws {
        try await withModel { model, _ in
            for mode in [OSDIEvaluationMode.dc, .transientInitialization] {
                let point4 = try evaluate(&model, .init(mode: mode, timeSeconds: 0, isNodeset: true), [1, 0, 0])
                #expect(point4.f[0] == 4)
                let point5 = try evaluate(&model, .init(mode: mode, timeSeconds: 0), [1, 0, 0])
                #expect(point5.f[0] == 2)
            }
        }
        for mode in [OSDIEvaluationMode.ac, .transient, .noise] {
            #expect(throws: OSDIContractError.self) {
                try OSDIEvaluationContext(mode: mode, timeSeconds: 0, noiseFrequencyHz: mode == .noise ? 1 : nil, isNodeset: true)
            }
        }
    }

    // MARK: Descriptions

    @Test func naturesAndDisciplinesAreReadCompletely() async throws {
        let library = try await load("capability")
        let natures = library.natures, disciplines = library.disciplines
        try library.close()
        #expect(natures.map(\.name) == ["Current", "Voltage", "Charge"])
        #expect(natures[0].integralNatureIndex == 2 && natures[2].derivativeNatureIndex == 0)
        #expect(natures[1].derivativeNatureIndex == nil && natures[2].parent.kind == 1 && natures[2].parent.index == 0)
        #expect(natures[0].attributes == [try OSDIAttribute(name: "abstol", value: .real(1e-12))])
        #expect(natures[1].attributes == [try OSDIAttribute(name: "abstol", value: .real(1e-6)),
                                          try OSDIAttribute(name: "units", value: .string("V"))])
        let electrical = try #require(disciplines.first)
        #expect(disciplines.count == 1 && electrical.name == "electrical" && electrical.domain == .continuous)
        #expect(electrical.flowNatureIndex == 0 && electrical.potentialNatureIndex == 1)
        #expect(electrical.flowAttributes == [try OSDIAttribute(name: "abstol", value: .real(1e-9))])
        #expect(electrical.potentialAttributes.isEmpty)
        #expect(electrical.userAttributes == [try OSDIAttribute(name: "revision", value: .integer(7))])
    }

    @Test func nodeNaturesResolve() async throws {
        try await withModel { model, library in
            let nodes = model.topology.nodes
            let unknowns = try nodes.map { try library.nature(for: $0.unknownNature)?.name }
            let residuals = try nodes.map { try library.nature(for: $0.residualNature)?.name }
            #expect(unknowns == ["Voltage", "Voltage", nil])
            #expect(residuals == ["Current", "Current", nil])
            #expect(throws: OSDIError.self) { let absent = try OSDINatureReference(kind: 1, index: 9); return try library.nature(for: absent) }
        }
    }

    @Test func inputsAndConstantEntriesAreFacts() async throws {
        try await withModel { model, _ in
            let inputs = [try OSDIModelInput(positiveNodeIndex: 0, negativeNodeIndex: 1),
                          try OSDIModelInput(positiveNodeIndex: 2, negativeNodeIndex: nil)]
            #expect(model.topology.inputs == inputs)
            func structure(_ row: Int, _ column: Int) -> OSDIJacobianStructure? {
                model.jacobianEntries.first { $0.equationNodeIndex == row && $0.unknownNodeIndex == column }?.structure
            }
            // Position (0, 0) merges a varying and a constant resistive contribution.
            #expect(structure(0, 0) == [.resistive, .reactive, .reactiveConstant])
            #expect(structure(0, 1) == [.resistive, .reactiveConstant])
            #expect(structure(0, 2) == [.resistive, .resistiveConstant, .reactiveConstant])
            #expect(model.jacobianEntries.count == 5)
        }
    }

    // MARK: Noise and options

    @Test func noiseLawValidationPrecedesEveryReader() async throws {
        try await withModel { model, _ in
            let noise = try OSDIEvaluationContext(mode: .noise, timeSeconds: 0, noiseFrequencyHz: 50)
            for fault in [81.0, 82.0] {
                try expectNative(19) {
                    _ = try model.evaluate(noise, unknowns: [1.0, 0, fault].span, previousState: [0.0].span) { view in
                        Issue.record("Published \(view.noiseDensities.count) densities with an invalid law")
                    }
                }
                let valid = try evaluate(&model, noise, [1, 0, 0])
                #expect(valid.noise.count == 3)
            }
        }
    }

    @Test func tableNoiseRequiresNoiseMode() async throws {
        try await withModel { model, _ in
            for mode in [OSDIEvaluationMode.dc, .ac, .transientInitialization, .transient] {
                let context = try OSDIEvaluationContext(mode: mode, timeSeconds: 0)
                try expectNative(24) {
                    _ = try model.evaluate(context, unknowns: [1.0, 0, 0].span,
                        previousState: [0.0].span) { view throws(OSDIError) in try view.noiseParameters(at: 2) }
                }
            }
        }
    }

    @Test func noiseParametersReproduceTheDensity() async throws {
        try await withModel { model, _ in
            #expect(model.noiseSources.map(\.kind) == [.white, .flicker, .table])
            let x = [1.0, 0, 0], previous = [0.0], frequency = 50.0
            let context = try OSDIEvaluationContext(mode: .noise, timeSeconds: 0, noiseFrequencyHz: frequency)
            let densities = try evaluate(&model, context, x).noise
            let laws = try model.evaluate(context, unknowns: x.span,
                previousState: previous.span) { view throws(OSDIError) in
                    try (0..<3).map { index throws(OSDIError) in try view.noiseParameters(at: index) }
                }
            #expect(laws == [OSDINoiseParameters(power: 4e-21, exponent: 0), OSDINoiseParameters(power: 1e-12, exponent: 1.25), nil])
            for (index, law) in laws.enumerated() {
                guard let law else { continue }
                #expect(abs(law.power / pow(frequency, law.exponent) - densities[index]) <= densities[index] * 1e-15)
            }
            try expectNative(24) {
                _ = try model.evaluate(.dc, unknowns: x.span,
                    previousState: previous.span) { view throws(OSDIError) in try view.noiseParameters(at: 0) }
            }
        }
    }

    @Test func optionsLeaveOtherValuesUnchanged() async throws {
        try await withModel(limitFunctions: OSDILimitFunction.spice3()) { model, _ in
            let x = [0.5, 0.1, 0.3]
            let base = try evaluate(&model, x, previous: [0.55])
            func expectSame(_ point: Point) {
                #expect(point.f == base.f && point.q == base.q && point.next == base.next)
                #expect(point.conductances == base.conductances && point.capacitances == base.capacitances)
            }
            expectSame(try evaluate(&model, .init(mode: .dc, timeSeconds: 0, includesOperatingPoint: true), x, previous: [0.55]))
            expectSame(try evaluate(&model, .init(mode: .dc, timeSeconds: 0, limiting: .enabled), x, previous: [0.55]))
        }
    }
}
