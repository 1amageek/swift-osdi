import OSDIContracts
import OSDIRuntime
import Testing

/// Loads that share one image must agree on its limit functions (LIM-6).
@Suite(.serialized, .timeLimit(.minutes(1)))
struct ConcurrentLimitBinding {
    private enum Attempt: Sendable {
        case loaded(OSDILibrary, usesStandard: Bool)
        case refused(code: Int32, usesStandard: Bool)
        case failed(String)
    }

    private static func attempt(_ artifact: EvaluationArtifact, _ functions: [OSDILimitFunction], usesStandard: Bool) async -> Attempt {
        do { return .loaded(try await artifact.loadAgain(limitFunctions: functions), usesStandard: usesStandard) }
        catch OSDIError.native(let issue) { return .refused(code: issue.code, usesStandard: usesStandard) }
        catch { return .failed("\(error)") }
    }

    private static func limitedValue(_ library: OSDILibrary) throws -> Double {
        var model = try OSDINativeModelPreparer().prepare(library: library, descriptorIndex: 0,
            options: OSDIPreparationOptions(parameters: [], simulationParameters: [],
                temperatureKelvin: 300, connectedTerminalCount: 2, limits: EvaluationFixtureRequest.limits(), suppliesDelayHistory: true))
        let x = [1.0, 0, 0], previous = [0.0]
        let context = try OSDIEvaluationContext(mode: .dc, timeSeconds: 0, limiting: .initializing)
        let value = Result { try OSDINativeModelEvaluator().evaluate(model: &model, context: context,
            unknowns: x.span, previousState: previous.span) { $0.nextState[0] } }
        model.close()
        return try value.get()
    }

    @Test func loadsOfOneImageUseOneCompleteSet() async throws {
        let fixtures = try await ProtocolFixtureCache.shared.fixtures()
        let path = try #require(fixtures.protocolLibraries["capability"]).path
        let standard = try OSDILimitFunction.spice3()
        let custom = [try OSDILimitFunction(name: "pnjlim") { _, limited, _, _, _, _ in limited.pointee = true; return 0.25 }]
        for _ in 0..<5 {
            // A new staging directory gives a new image with an empty table.
            let artifact = try EvaluationArtifact(path, retention: .kept)
            let attempts = await withTaskGroup(of: Attempt.self, returning: [Attempt].self) { group in
                for index in 0..<16 {
                    let usesStandard = index.isMultiple(of: 2)
                    group.addTask { await Self.attempt(artifact, usesStandard ? standard : custom, usesStandard: usesStandard) }
                }
                var attempts: [Attempt] = []
                for await attempt in group { attempts.append(attempt) }
                return attempts
            }
            var libraries: [OSDILibrary] = [], winners: Set<Bool> = [], refused: Set<Bool> = []
            for attempt in attempts {
                switch attempt {
                case .loaded(let library, let usesStandard): libraries.append(library); winners.insert(usesStandard)
                case .refused(let code, let usesStandard): #expect(code == 23); refused.insert(usesStandard)
                case .failed(let reason): Issue.record("\(reason)")
                }
            }
            #expect(libraries.count == 8 && winners.count == 1 && refused.count == 1)
            #expect(winners.isDisjoint(with: refused))
            // The refused loads changed nothing for the owners of the image.
            for library in libraries {
                #expect(try Self.limitedValue(library) == (winners.contains(true) ? 0.6 : 0.25))
                try library.close()
            }
            try await artifact.source.close().wait()
        }
    }
}
