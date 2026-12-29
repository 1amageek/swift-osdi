import OSDIContracts

/// The immutable facts that an evaluation view needs. One reference avoids a reference-count
/// change for each array in every evaluation.
internal final class OSDIEvaluationFacts: Sendable {
    let topology: OSDIPreparedTopology
    let operatingPoints: [OSDIParameterInfo]
    let noiseSources: [OSDINoiseSourceInfo]
    let limits: OSDIEvaluationLimits

    init(topology: OSDIPreparedTopology, operatingPoints: [OSDIParameterInfo],
         noiseSources: [OSDINoiseSourceInfo], limits: OSDIEvaluationLimits) {
        self.topology = topology; self.operatingPoints = operatingPoints
        self.noiseSources = noiseSources; self.limits = limits
    }
}
