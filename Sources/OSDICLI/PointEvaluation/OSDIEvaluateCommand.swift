import CircuiteFoundation
import CircuiteFoundationCrypto
import CircuiteFoundationFileSystem
import Foundation
import OSDIContracts
import OSDIRuntime

enum OSDIEvaluateCommand {
    static func run(arguments args: [String], images: OSDIImageDirectory) async -> Bool {
        var output: URL?
        var request: OSDIEvaluateRequest?
        var binding: OSDIEvaluateReport.Binding?
        do {
            guard args.count == 4, args[0] == "--request", args[2] == "--output" else {
                throw OSDIEvaluateFailure.invalidRequest("Expected --request PATH --output PATH")
            }
            output = URL(fileURLWithPath: args[3])
            let bytes = try Data(contentsOf: URL(fileURLWithPath: args[1]))
            binding = try requestBinding(bytes)
            let decoded = try OSDIRequestFormat.decode(OSDIEvaluateRequest.self, from: bytes,
                                                       supporting: OSDIEvaluateRequest.supportedSchemaVersion)
            request = decoded
            let report = try await execute(decoded, binding: binding!, images: images)
            try save(report, to: output!)
            if decoded.operation == "prepare" {
                print("OSDI preparation passed; topology and parameter facts only" + summary(report.prepared?.setupOutcomes))
            } else {
                let setup = summary(report.prepared?.setupOutcomes, label: "setup outcomes")
                print("OSDI point evaluation passed; raw F/Q/G/C only, no circuit solution" + setup + summary(report.evaluation?.outcomes))
            }
        } catch {
            let report = OSDIEvaluateReport(succeeded: false, requestBinding: binding,
                input: request, failure: classify(error))
            do {
                if let output { try save(report, to: output) }
                else { FileHandle.standardError.write(try JSONEncoder().encode(report)) }
            } catch {
                FileHandle.standardError.write(Data("OSDI report write failed: \(error)\n".utf8))
            }
            return false
        }
        return true
    }

    /// States the outcomes of a model, because the caller decides whether the analysis goes on.
    private static func summary(_ outcomes: [String]?, label: String = "outcomes") -> String {
        guard let outcomes, !outcomes.isEmpty else { return "" }
        return "; \(label): " + outcomes.joined(separator: ", ")
    }

    private static func requestBinding(_ data: Data) throws -> OSDIEvaluateReport.Binding {
        // The request is copied once at the external JSON/hash boundary, outside model evaluation.
        let bytes = Array(data)
        let count = UInt64(bytes.count)
        let limits = try ContentDigestSessionLimits(maximumChunkByteCount: max(count, 1),
            maximumTotalByteCount: max(count, 1), maximumUpdateCount: 1)
        let result = try SHA256ContentDigester().digest(using: .sha256, limits: limits) { (lease: borrowing ContentDigestUpdateLease) throws(ContentDigestError) in
            try lease.update(bytes)
        }
        return .init(sha256: result.digest.hexadecimalValue, byteCount: result.totalByteCount)
    }

    private static func execute(_ request: OSDIEvaluateRequest,
                                binding: OSDIEvaluateReport.Binding, images: OSDIImageDirectory) async throws -> OSDIEvaluateReport {
        let options = try request.preparationOptions()
        let file = URL(fileURLWithPath: request.libraryPath).standardizedFileURL
        let reference = try ArtifactReference(
            digest: ContentDigest(algorithm: .sha256, hexadecimalValue: request.expectedSHA256),
            byteCount: request.expectedByteCount,
            descriptor: .init(role: .input, kind: .model, format: try .init(rawValue: "osdi")))
        let rootID = try ArtifactRootID(rawValue: "osdi-evaluate")
        let source = try ArtifactRootCapability(rootID: rootID,
            directoryURL: file.deletingLastPathComponent(), digester: SHA256ContentDigester())
        var failure: (any Error)?
        var report: OSDIEvaluateReport?
        do {
            let availability = ArtifactAvailability.local(artifactID: reference.id, rootID: rootID,
                relativePath: try ArtifactRelativePath(segments: [file.lastPathComponent]))
            let b = request.readBudget
            let budget = try ArtifactAccessBudget(maximumPageByteCount: b.maximumPageByteCount,
                maximumTotalByteCount: b.maximumTotalByteCount, maximumPageCount: b.maximumPageCount,
                maximumWorkUnitCount: b.maximumWorkUnitCount,
                maximumDurationNanoseconds: b.maximumDurationNanoseconds)
            let intent = try ArtifactAccessIntent(expectedReference: reference,
                availability: availability, operation: .read, budget: budget)
            let l = request.limits
            let limits = try OSDILoadLimits(maximumDescriptors: l.maximumDescriptors,
                maximumMetadataBytes: l.maximumMetadataBytes, maximumStorageBytes: l.maximumStorageBytes)
            let functions = try request.selectedLimitFunctions()
            let loader = try images.loader(limitFunctions: functions)
            let library = try await loader.load(intent, source: source, limits: limits)
            do {
                report = try evaluate(request, binding: binding, library: library, options: options)
            } catch { failure = error }
            do { try library.close() }
            catch { failure = combine(failure, cleanup: error) }
        } catch { failure = error }
        let termination = await source.close()
        do { try await termination.wait() }
        catch { failure = combine(failure, cleanup: .host(operation: "closeSource", underlying: error)) }
        if let failure { throw failure }
        guard let report else { throw OSDIEvaluateFailure.invalidRequest("Evaluation produced no report") }
        return report
    }

    private static func evaluate(_ request: OSDIEvaluateRequest,
                                 binding: OSDIEvaluateReport.Binding,
                                 library: borrowing OSDILibrary,
                                 options: borrowing OSDIPreparationOptions) throws -> OSDIEvaluateReport {
        guard library.descriptors.indices.contains(request.descriptorIndex) else {
            throw OSDIEvaluateFailure.invalidRequest("Descriptor index is out of range")
        }
        var model = try library.makeModel(descriptorIndex: request.descriptorIndex, options: options)
        defer { model.close() }
        let prepared = OSDIEvaluateReport.Prepared(model, library: library)
        let descriptor = OSDIEvaluateReport.Descriptor(library.descriptors[request.descriptorIndex],
            stride: library.descriptorStride)
        if request.operation == "prepare" {
            return OSDIEvaluateReport(succeeded: true, requestBinding: binding, input: request,
                descriptor: descriptor, prepared: prepared)
        }
        guard let localUnknowns = request.localUnknowns, let previousState = request.previousState,
              let context = try request.context?.checked() else {
            throw OSDIEvaluateFailure.invalidUnknowns("Evaluate requires an explicit context and explicit localUnknowns and previousState arrays")
        }
        guard localUnknowns.count == model.topology.activeUnknownCount,
              localUnknowns.allSatisfy({ $0.isFinite }),
              previousState.count == model.topology.stateCount,
              previousState.allSatisfy({ $0.isFinite }) else {
            throw OSDIEvaluateFailure.invalidUnknowns("Expected \(model.topology.activeUnknownCount) active unknowns and \(model.topology.stateCount) previous-state values; received \(localUnknowns.count) and \(previousState.count). Every value must be finite and follow prepared order.")
        }
        let operatingPointNames = model.operatingPointMetadata.map { $0.names[0] }
        let delayCount = model.topology.delays.count, noiseCount = context.mode == .noise ? model.noiseSources.count : 0
        let evaluation = try model.evaluate(context, unknowns: localUnknowns.span,
                                            previousState: previousState.span) { view throws(OSDIError) in
            var diagnostics: [OSDIEvaluateReport.Diagnostic] = []
            for index in 0..<view.diagnosticCount { diagnostics.append(.init(try view.diagnostic(at: index))) }
            var operatingPoint: [OSDIEvaluateReport.NamedValue]?
            if context.includesOperatingPoint {
                var values: [OSDIEvaluateReport.NamedValue] = []
                for (index, name) in operatingPointNames.enumerated() {
                    values.append(.init(name: name, value: .init(try view.operatingPointValue(at: index))))
                }
                operatingPoint = values
            }
            var delays: [OSDIEvaluateReport.DelayValue] = []
            for index in 0..<delayCount {
                let delay = try view.delay(at: index)
                delays.append(.init(delaySeconds: delay.delaySeconds, maximumDelaySeconds: delay.maximumDelaySeconds))
            }
            var noiseParameters: [OSDIEvaluateReport.NoiseParameters] = []
            for index in 0..<noiseCount {
                guard let law = try view.noiseParameters(at: index) else { continue }
                noiseParameters.append(.init(index: index, power: law.power, exponent: law.exponent))
            }
            return OSDIEvaluateReport.Evaluation(outcomes: OSDIEvaluateReport.names(view.outcomes),
                f: materialize(view.f), q: materialize(view.q),
                conductances: materialize(view.conductances), capacitances: materialize(view.capacitances),
                nextState: materialize(view.nextState), noiseDensities: materialize(view.noiseDensities),
                noiseParameters: noiseParameters, maximumTimestep: view.maximumTimestep, operatingPoint: operatingPoint,
                resistiveLimitingCorrections: materialize(view.resistiveLimitingCorrections),
                reactiveLimitingCorrections: materialize(view.reactiveLimitingCorrections),
                delays: delays, diagnostics: diagnostics)
        }
        return OSDIEvaluateReport(succeeded: true, requestBinding: binding, input: request,
            descriptor: descriptor, prepared: prepared, evaluation: evaluation)
    }

    private static func materialize(_ span: borrowing Span<Double>) -> [Double] {
        // Owned JSON output is the serialization boundary for the borrowed native result.
        var result: [Double] = []
        result.reserveCapacity(span.count)
        for index in 0..<span.count { result.append(span[index]) }
        return result
    }

    private static func combine(_ primary: (any Error)?, cleanup: OSDIError) -> OSDIError {
        guard let primary else { return cleanup }
        return .cleanup(primary: (primary as? OSDIError) ?? .host(operation: "evaluate", underlying: primary),
            secondary: cleanup)
    }

    private static func save(_ report: OSDIEvaluateReport, to path: URL) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(report)
        try data.write(to: path, options: .atomic)
        let reread = try Data(contentsOf: path)
        guard reread == data else { throw OSDIEvaluateFailure.reportRoundTrip }
        _ = try JSONDecoder().decode(OSDIEvaluateReport.self, from: reread)
    }

    private static func classify(_ error: any Error) -> OSDIEvaluateReport.Failure {
        var reason = "runtime_failure"
        var native: OSDINativeIssue?
        if let error = error as? OSDIEvaluateFailure {
            switch error {
            case .invalidRequest: reason = "invalid_request"
            case .invalidParameter: reason = "invalid_parameter"
            case .invalidTemperature: reason = "invalid_temperature"
            case .invalidUnknowns: reason = "invalid_unknowns"
            case .unsupportedCapability: reason = "unsupported_capability"
            case .reportRoundTrip: reason = "report_round_trip"
            }
        } else if let error = error as? OSDIError {
            switch error {
            case .native(let issue):
                native = issue
                // Preserve the pinned COSDI status while giving CLI callers an actionable category.
                switch issue.code {
                case 7, 20: reason = "resource_limit"
                case 22, 23: reason = "limit_function"
                case 25: reason = "delay_history_required"
                case 12: reason = "unsupported_capability"
                case 13, 14, 15, 21: reason = "invalid_parameter"
                case 16: reason = "native_setup"
                case 17, 19: reason = "native_evaluation"
                case 18: reason = "invalid_unknowns"
                default: reason = "native_execution"
                }
            case .artifact: reason = "artifact_access"
            case .artifactClose: reason = "artifact_close"
            case .identityMismatch: reason = "identity_mismatch"
            case .cancelled: reason = "cancelled"
            case .resourceLimit: reason = "resource_limit"
            case .libraryInUse: reason = "library_in_use"
            case .closed: reason = "library_closed"
            case .contract: reason = "invalid_parameter_or_options"
            case .cleanup, .pendingCleanup, .cleanupRequired: reason = "cleanup_failure"
            default: break
            }
        } else if error is OSDIRequestFormat.Unsupported { reason = "unsupported_schema"
        } else if error is DecodingError { reason = "invalid_request" }
        return .init(reason: reason, detail: String(describing: error), nativeStatus: native?.code,
            descriptorIndex: native?.descriptorIndex, field: native?.field,
            modelFlags: native?.modelFlags, setupErrorCount: native?.setupErrorCount,
            setupErrorCode: native?.setupErrorCode, setupParameterID: native?.setupParameterID)
    }
}
