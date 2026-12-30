import COSDI
import CircuiteFoundation
import OSDIContracts
import Synchronization

/// Exclusive transferable native point session. Configuration and topology are immutable.
public struct OSDIPreparedModel: ~Copyable, Sendable {
    internal struct State { var handle: OpaquePointer? }
    private let state: Mutex<State>
    private var lease: OSDIStorageLease?
    private let limits: OSDIEvaluationLimits
    private let facts: OSDIEvaluationFacts
    internal let descriptorIndex: UInt32
    internal let precisionPreparation: OSDIPreparationOptions
    internal let precisionModelReference: ArtifactReference
    public let topology: OSDIPreparedTopology
    /// The positions that can be nonzero, unique and in ascending row-major order.
    public let jacobianEntries: [OSDIJacobianEntry]
    public let noiseSources: [OSDINoiseSourceInfo]
    public let parameterMetadata: [OSDIParameterInfo]
    /// The values that an evaluation can calculate in addition to the equations, such as `gm`.
    public let operatingPointMetadata: [OSDIParameterInfo]
    /// The finish and stop requests that the model made during its setup.
    public let setupOutcomes: OSDIEvaluationOutcomes
    public let resolvedParameters: [OSDIResolvedParameter]
    public let diagnostics: [OSDIDiagnostic]

    internal init(handle: sending OpaquePointer, lease: consuming OSDIStorageLease,
                  topology: OSDIPreparedTopology, jacobianEntries: [OSDIJacobianEntry], noiseSources: [OSDINoiseSourceInfo], parameterMetadata: [OSDIParameterInfo],
                  resolvedParameters: [OSDIResolvedParameter], setupOutcomes: OSDIEvaluationOutcomes, diagnostics: [OSDIDiagnostic],
                  limits: OSDIEvaluationLimits, preparation: OSDIPreparationOptions, modelReference: ArtifactReference) {
        precisionPreparation = preparation; precisionModelReference = modelReference
        state = Mutex(State(handle: handle))
        descriptorIndex = UInt32(lease.descriptor.index)
        self.lease = consume lease
        self.topology = topology; self.jacobianEntries = jacobianEntries; self.noiseSources = noiseSources; self.parameterMetadata = parameterMetadata
        let operatingPoints = parameterMetadata.filter { $0.kind == .operatingPoint }
        operatingPointMetadata = operatingPoints
        facts = OSDIEvaluationFacts(topology: topology, operatingPoints: operatingPoints, noiseSources: noiseSources, limits: limits)
        self.setupOutcomes = setupOutcomes
        self.resolvedParameters = resolvedParameters; self.diagnostics = diagnostics; self.limits = limits
    }

    /// Frees native buffers before releasing the image lease. Repeated calls are harmless.
    public mutating func close() {
        let handle = state.withLock { $0.handle.take() }
        if let handle { cs_osdi_evaluator_destroy(handle) }
        lease = nil
    }

    deinit {
        let handle = state.withLock { $0.handle.take() }
        if let handle { cs_osdi_evaluator_destroy(handle) }
    }

    /// Evaluates the model once and gives the result to `body`.
    ///
    /// The evaluation neither solves a circuit nor accepts the next state. The result is valid only
    /// during the call of `body`.
    ///
    /// - Parameters:
    ///   - context: The analysis, its time and the requested options.
    ///   - unknowns: One value for each active unknown, in the order of `topology`.
    ///   - previousState: One value for each state.
    /// - Returns: The value that `body` returns.
    /// - Throws: The reason why the evaluation failed, without a call of `body`, or the error of `body`.
    public mutating func evaluate<Result>(_ context: OSDIEvaluationContext, unknowns: borrowing Span<Double>, previousState: borrowing Span<Double>,
                                          _ body: (OSDIEvaluationView) throws(OSDIError) -> Result) throws(OSDIError) -> Result {
        guard let handle = state.withLock({ $0.handle }) else { throw .closed }
        guard unknowns.count == topology.activeUnknownCount, previousState.count == topology.stateCount else { throw .invalidRange }
        var error = cs_osdi_error()
        var nativeContext = cs_osdi_evaluation_context(mode: context.mode.rawValue, time_seconds: context.timeSeconds,
            noise_frequency_hz: context.noiseFrequencyHz ?? 0,
            limiting: context.limiting.rawValue, operating_point: context.includesOperatingPoint ? 1 : 0, nodeset: context.isNodeset ? 1 : 0)
        let (status, result) = unknowns.withUnsafeBufferPointer { values in
            previousState.withUnsafeBufferPointer { previous in
                var result = cs_osdi_result_view()
                let status = cs_osdi_evaluate_context(handle, &nativeContext, values.baseAddress, UInt64(values.count), previous.baseAddress,
                    UInt64(previous.count), &result, &error)
                return (status, result)
            }
        }
        guard status == 0 else { throw .native(NativeIssueBridge.issue(error)) }
        let nodes = topology.nodes.count, states = topology.stateCount
        let entries = jacobianEntries.count
        guard Int(result.node_count) == nodes,
              Int(result.active_unknown_count) == topology.activeUnknownCount, Int(result.state_count) == states,
              nodes == 0 || (result.f != nil && result.q != nil),
              Int(result.jacobian_count) == entries,
              entries == 0 || (result.jacobian_g != nil && result.jacobian_c != nil),
              states == 0 || result.next_state != nil,
              result.noise_count == (context.mode == .noise ? noiseSources.count : 0),
              result.noise_count == 0 || result.noise_densities != nil,
              context.limiting == .disabled || nodes == 0 || (result.limit_f != nil && result.limit_q != nil),
              Int(result.delay_count) == topology.delays.count, result.delay_count == 0 || result.delays != nil,
              result.has_maximum_timestep <= 1,
              result.has_maximum_timestep == 0 || (result.maximum_timestep.isFinite && result.maximum_timestep > 0),
              result.diagnostic_count <= limits.maximumDiagnosticCount,
              result.diagnostic_count == 0 || result.diagnostics != nil else { throw .invalidRange }
        let f = nodes == 0 ? Span<Double>() : Span(_unsafeStart: result.f!, count: nodes)
        let q = nodes == 0 ? Span<Double>() : Span(_unsafeStart: result.q!, count: nodes)
        let conductances = entries == 0 ? Span<Double>() : Span(_unsafeStart: result.jacobian_g!, count: entries)
        let capacitances = entries == 0 ? Span<Double>() : Span(_unsafeStart: result.jacobian_c!, count: entries)
        let next = states == 0 ? Span<Double>() : Span(_unsafeStart: result.next_state!, count: states)
        let noise = result.noise_count == 0 ? Span<Double>() : Span(_unsafeStart: result.noise_densities!, count: Int(result.noise_count))
        let hasCorrections = context.limiting != .disabled && nodes > 0
        let limitF = hasCorrections ? Span(_unsafeStart: result.limit_f!, count: nodes) : Span<Double>()
        let limitQ = hasCorrections ? Span(_unsafeStart: result.limit_q!, count: nodes) : Span<Double>()
        return try body(OSDIEvaluationView(f: f, q: q, conductances: conductances, capacitances: capacitances, nextState: next, noiseDensities: noise,
            maximumTimestep: result.has_maximum_timestep == 0 ? nil : result.maximum_timestep, outcomes: OSDIEvaluationOutcomes(rawValue: result.model_flags),
            resistiveLimitingCorrections: limitF, reactiveLimitingCorrections: limitQ,
            diagnosticCount: Int(result.diagnostic_count), nativeDiagnostics: result.diagnostics,
            nativeDelays: result.delays, evaluator: handle, facts: facts))
    }
}
