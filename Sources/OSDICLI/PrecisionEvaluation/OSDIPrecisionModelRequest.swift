import OSDIContracts

/// The model part of a precision request.
///
/// Precision files keep this form when the point request changes. `schemaVersion` and `profile`
/// belong to this form alone.
struct OSDIPrecisionModelRequest: Codable {
    let schemaVersion: Int
    let profile: String
    let operation: String
    let context: OSDIEvaluateRequest.Context?
    let limitFunctions: String?
    let suppliesDelayHistory: Bool?
    let libraryPath: String
    let expectedSHA256: String
    let expectedByteCount: UInt64
    let limits: OSDIEvaluateRequest.Limits
    let readBudget: OSDIEvaluateRequest.ReadBudget
    let descriptorIndex: Int
    let parameters: [OSDIEvaluateRequest.Parameter]
    let simulationParameters: [OSDIEvaluateRequest.SimulationParameter]
    let temperatureKelvin: Double
    let connectedTerminalCount: Int
    let evaluationLimits: OSDIEvaluateRequest.EvaluationLimits
    let localUnknowns: [Double]?
    let previousState: [Double]?

    func preparationOptions() throws -> OSDIPreparationOptions {
        guard (1...3).contains(schemaVersion) else { throw OSDIEvaluateFailure.invalidRequest("Unsupported schema version") }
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
        }
        return try OSDIEvaluateRequest(limitFunctions: limitFunctions, suppliesDelayHistory: suppliesDelayHistory,
            context: context, schemaVersion: OSDIEvaluateRequest.supportedSchemaVersion, operation: operation,
            libraryPath: libraryPath, expectedSHA256: expectedSHA256, expectedByteCount: expectedByteCount,
            limits: limits, readBudget: readBudget, descriptorIndex: descriptorIndex, parameters: parameters,
            simulationParameters: simulationParameters, temperatureKelvin: temperatureKelvin,
            connectedTerminalCount: connectedTerminalCount, evaluationLimits: evaluationLimits,
            localUnknowns: localUnknowns, previousState: previousState).preparationOptions()
    }
}
