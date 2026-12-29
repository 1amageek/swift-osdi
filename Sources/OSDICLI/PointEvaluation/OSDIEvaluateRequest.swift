import Foundation
import OSDIContracts
import OSDIRuntime

struct OSDIEvaluateRequest: Codable {
    struct Limits: Codable {
        let maximumDescriptors: UInt32
        let maximumMetadataBytes: UInt64
        let maximumStorageBytes: UInt64
    }
    struct ReadBudget: Codable {
        let maximumPageByteCount: UInt64
        let maximumTotalByteCount: UInt64
        let maximumPageCount: UInt64
        let maximumWorkUnitCount: UInt64
        let maximumDurationNanoseconds: UInt64
    }
    struct EvaluationLimits: Codable {
        let maximumWorkspaceBytes: UInt64
        let maximumDiagnosticCount: UInt32
        let maximumDiagnosticBytes: UInt64
        let maximumStringBytes: UInt64
    }
    struct Value: Codable {
        let kind: String
        let real: Double?
        let integer: Int32?
        let string: String?
        let reals: [Double]?
        let integers: [Int32]?
        let strings: [String]?
        /// The name of a nonfinite real result, which JSON numbers cannot represent.
        let nonfinite: String?

        private init(kind: String, real: Double? = nil, integer: Int32? = nil, string: String? = nil,
                     reals: [Double]? = nil, integers: [Int32]? = nil, strings: [String]? = nil, nonfinite: String? = nil) {
            self.kind = kind; self.real = real; self.integer = integer; self.string = string
            self.reals = reals; self.integers = integers; self.strings = strings; self.nonfinite = nonfinite
        }

        init(_ value: OSDIParameterValue) {
            switch value {
            case .real(let value) where !value.isFinite:
                self.init(kind: "real", nonfinite: value.isNaN ? "nan" : value > 0 ? "infinity" : "-infinity")
            case .real(let value): self.init(kind: "real", real: value)
            case .integer(let value): self.init(kind: "integer", integer: value)
            case .string(let value): self.init(kind: "string", string: value)
            case .realArray(let values): self.init(kind: "realArray", reals: values)
            case .integerArray(let values): self.init(kind: "integerArray", integers: values)
            case .stringArray(let values): self.init(kind: "stringArray", strings: values)
            }
        }

        func runtimeValue() throws -> OSDIParameterValue {
            let given = [real != nil, integer != nil, string != nil, reals != nil, integers != nil, strings != nil, nonfinite != nil]
            guard given.count(where: { $0 }) == 1 else { throw OSDIEvaluateFailure.invalidParameter("Expected exactly one value") }
            switch kind {
            case "real" where integer == nil && string == nil:
                guard let real, real.isFinite else { throw OSDIEvaluateFailure.invalidParameter("Expected a finite real scalar") }
                return .real(real)
            case "integer" where real == nil && string == nil:
                guard let integer else { throw OSDIEvaluateFailure.invalidParameter("Expected an Int32 scalar") }
                return .integer(integer)
            case "string" where real == nil && integer == nil:
                guard let string, !string.utf8.contains(0) else { throw OSDIEvaluateFailure.invalidParameter("Expected a NUL-free string scalar") }
                return .string(string)
            case "realArray":
                guard let reals else { throw OSDIEvaluateFailure.invalidParameter("Expected reals") }
                return .realArray(reals)
            case "integerArray":
                guard let integers else { throw OSDIEvaluateFailure.invalidParameter("Expected integers") }
                return .integerArray(integers)
            case "stringArray":
                guard let strings else { throw OSDIEvaluateFailure.invalidParameter("Expected strings") }
                return .stringArray(strings)
            default: throw OSDIEvaluateFailure.invalidParameter("Unknown or conflicting value type")
            }
        }
    }
    struct Parameter: Codable {
        let name: String
        let scope: String
        let value: Value

        func assignment() throws -> OSDIParameterAssignment {
            let resolvedScope: OSDIParameterScope
            switch scope {
            case "model": resolvedScope = .model
            case "instance": resolvedScope = .instance
            default: throw OSDIEvaluateFailure.invalidParameter("Unknown parameter scope")
            }
            return try OSDIParameterAssignment(name: name, scope: resolvedScope, value: value.runtimeValue())
        }
    }
    struct SimulationParameter: Codable {
        let name: String
        let value: Value

        func assignment() throws -> OSDISimulationParameter {
            let value = try value.runtimeValue()
            guard value.type != .integer else {
                throw OSDIEvaluateFailure.invalidParameter("Simulation parameters require real or string values")
            }
            return try OSDISimulationParameter(name: name, value: value)
        }
    }

    struct Context: Codable {
        let mode: String
        let timeSeconds: Double
        let noiseFrequencyHz: Double?
        /// `disabled`, `initializing` or `enabled`.
        let limiting: String?
        let operatingPoint: Bool?
        let nodeset: Bool?
    }
    /// The limit functions to use: `spice3` or nothing.
    let limitFunctions: String?
    let suppliesDelayHistory: Bool?
    let context: Context?

    let schemaVersion: Int
    let operation: String
    let libraryPath: String
    let expectedSHA256: String
    let expectedByteCount: UInt64
    let limits: Limits
    let readBudget: ReadBudget
    let descriptorIndex: Int
    let profile: String
    let parameters: [Parameter]
    let simulationParameters: [SimulationParameter]
    let temperatureKelvin: Double
    let connectedTerminalCount: Int
    let evaluationLimits: EvaluationLimits
    let localUnknowns: [Double]?
    let previousState: [Double]?

    func evaluationContext() throws -> OSDIEvaluationContext {
        guard schemaVersion >= 2 else { return .dc }
        guard let context else { throw OSDIEvaluateFailure.invalidRequest("Explicit dynamic context is required") }
        let mode: OSDIEvaluationMode
        switch context.mode {
        case "dc": mode = .dc
        case "ac": mode = .ac
        case "transient": mode = .transient
        case "transientInitialization": mode = .transientInitialization
        case "noise": mode = .noise
        default: throw OSDIEvaluateFailure.unsupportedCapability("Unknown evaluation mode")
        }
        let limiting: OSDILimitingRequest
        switch context.limiting ?? "disabled" {
        case "disabled": limiting = .disabled
        case "initializing": limiting = .initializing
        case "enabled": limiting = .enabled
        default: throw OSDIEvaluateFailure.unsupportedCapability("Unknown limiting request")
        }
        return try OSDIEvaluationContext(mode: mode, timeSeconds: context.timeSeconds,
            noiseFrequencyHz: context.noiseFrequencyHz, limiting: limiting,
            includesOperatingPoint: context.operatingPoint ?? false, isNodeset: context.nodeset ?? false)
    }

    func selectedLimitFunctions() throws -> [OSDILimitFunction] {
        switch limitFunctions {
        case nil: return []
        case "spice3": return try OSDILimitFunction.spice3()
        default: throw OSDIEvaluateFailure.unsupportedCapability("Unknown limit functions")
        }
    }

    func preparationOptions() throws -> OSDIPreparationOptions {
        guard (1...3).contains(schemaVersion) else { throw OSDIEvaluateFailure.invalidRequest("Unsupported schema version") }
        guard operation == "prepare" || operation == "evaluate" else {
            throw OSDIEvaluateFailure.invalidRequest("Expected prepare or evaluate operation")
        }
        if schemaVersion < 3 {
            guard limitFunctions == nil, suppliesDelayHistory == nil, context?.limiting == nil,
                  context?.operatingPoint == nil, context?.nodeset == nil else {
                throw OSDIEvaluateFailure.unsupportedCapability("Limiting, operating point, nodeset and delays require schema 3")
            }
        }
        if schemaVersion == 1 {
            guard profile == "dc-static-point", context == nil else {
                throw OSDIEvaluateFailure.unsupportedCapability("Schema 1 requires the unchanged dc-static-point profile")
            }
        } else {
            guard profile == (schemaVersion == 2 ? "dynamic-point" : "complete-point"), context != nil else {
                throw OSDIEvaluateFailure.unsupportedCapability("Schema 2 requires dynamic-point, schema 3 requires complete-point, and both require an explicit context")
            }
            _ = try evaluationContext()
        }
        guard temperatureKelvin.isFinite, temperatureKelvin > 0 else { throw OSDIEvaluateFailure.invalidTemperature }
        guard descriptorIndex >= 0, connectedTerminalCount >= 0 else {
            throw OSDIEvaluateFailure.invalidRequest("Negative descriptor index or terminal count")
        }
        let l = evaluationLimits
        return try OSDIPreparationOptions(parameters: parameters.map { try $0.assignment() },
            simulationParameters: simulationParameters.map { try $0.assignment() },
            temperatureKelvin: temperatureKelvin, connectedTerminalCount: connectedTerminalCount,
            limits: OSDIEvaluationLimits(maximumWorkspaceBytes: l.maximumWorkspaceBytes,
                maximumDiagnosticCount: l.maximumDiagnosticCount,
                maximumDiagnosticBytes: l.maximumDiagnosticBytes, maximumStringBytes: l.maximumStringBytes),
            suppliesDelayHistory: suppliesDelayHistory ?? false)
    }
}
