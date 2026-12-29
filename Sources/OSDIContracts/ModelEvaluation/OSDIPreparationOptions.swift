/// Immutable point-model configuration. Changing it requires preparing a new session.
public struct OSDIPreparationOptions: Sendable, Equatable {
    public let parameters: [OSDIParameterAssignment]
    public let simulationParameters: [OSDISimulationParameter]
    public let temperatureKelvin: Double
    public let connectedTerminalCount: Int
    public let limits: OSDIEvaluationLimits
    /// `true` if the caller keeps the history of delayed waveforms and adds their equations.
    public let suppliesDelayHistory: Bool

    public init(parameters: [OSDIParameterAssignment], simulationParameters: [OSDISimulationParameter],
                temperatureKelvin: Double, connectedTerminalCount: Int,
                limits: OSDIEvaluationLimits, suppliesDelayHistory: Bool = false) throws(OSDIContractError) {
        guard temperatureKelvin.isFinite, temperatureKelvin > 0,
              connectedTerminalCount >= 0 else { throw .invalidPreparation }
        var names = Set<String>()
        for parameter in simulationParameters {
            guard names.insert(parameter.name).inserted else { throw .invalidParameterValue }
        }
        self.parameters = parameters
        self.simulationParameters = simulationParameters
        self.temperatureKelvin = temperatureKelvin
        self.connectedTerminalCount = connectedTerminalCount
        self.limits = limits
        self.suppliesDelayHistory = suppliesDelayHistory
    }
}
