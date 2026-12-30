import OSDIRuntime

/// The facts of the ordinary model in a precision report.
struct OSDIPrecisionPreparedReport: Codable {
    let noiseSources: [OSDIEvaluateReport.NoiseSource]
    let topology: OSDIEvaluateReport.Topology
    let parameterMetadata: [OSDIEvaluateReport.ParameterInfo]
    let resolvedParameters: [OSDIEvaluateReport.ResolvedParameter]
    let diagnostics: [OSDIEvaluateReport.Diagnostic]

    init(_ model: borrowing OSDIPreparedModel) {
        noiseSources = model.noiseSources.map(OSDIEvaluateReport.NoiseSource.init)
        topology = .init(model.topology)
        parameterMetadata = model.parameterMetadata.map(OSDIEvaluateReport.ParameterInfo.init)
        resolvedParameters = model.resolvedParameters.map(OSDIEvaluateReport.ResolvedParameter.init)
        diagnostics = model.diagnostics.map(OSDIEvaluateReport.Diagnostic.init)
    }
}
