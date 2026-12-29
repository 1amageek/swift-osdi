import COSDI
import OSDIContracts

/// Scoped native buffers; F/Q use raw nodes and G/C are raw-node row-major matrices.
///
/// `g` and `c` are empty if the context asks only for the entries.
public struct OSDIEvaluationView: ~Escapable {
    public let f: Span<Double>
    public let q: Span<Double>
    public let g: Span<Double>
    public let c: Span<Double>
    /// The value of `g` at each entry of `OSDIPreparedModel.jacobianEntries`.
    public let entryConductances: Span<Double>
    /// The value of `c` at each entry of `OSDIPreparedModel.jacobianEntries`.
    public let entryCapacitances: Span<Double>
    public let nextState: Span<Double>
    public let noiseDensities: Span<Double>
    public let maximumTimestep: Double?
    /// The limiting, finish and stop reports of the model. The values are valid with each of them.
    public let outcomes: OSDIEvaluationOutcomes
    /// The resistive part of `J * (limited - unknowns)` for each raw node; empty while limiting is disabled.
    ///
    /// The residual at the unknowns is, to first order, `f` minus this value.
    public let resistiveLimitingCorrections: Span<Double>
    /// The reactive part of `J * (limited - unknowns)` for each raw node; empty while limiting is disabled.
    public let reactiveLimitingCorrections: Span<Double>
    public let diagnosticCount: Int
    private let evaluator: OpaquePointer
    private let nativeDelays: UnsafePointer<cs_osdi_delay_value>?
    private let facts: OSDIEvaluationFacts
    private let nativeDiagnostics: UnsafePointer<cs_osdi_diagnostic>?

    @_lifetime(copy f, copy q, copy g, copy c, copy entryConductances, copy entryCapacitances, copy nextState, copy noiseDensities, copy resistiveLimitingCorrections, copy reactiveLimitingCorrections)
    internal init(f: Span<Double>, q: Span<Double>, g: Span<Double>, c: Span<Double>,
                  entryConductances: Span<Double>, entryCapacitances: Span<Double>,
                  nextState: Span<Double>, noiseDensities: Span<Double>, maximumTimestep: Double?, outcomes: OSDIEvaluationOutcomes,
                  resistiveLimitingCorrections: Span<Double>, reactiveLimitingCorrections: Span<Double>, diagnosticCount: Int,
                  nativeDiagnostics: UnsafePointer<cs_osdi_diagnostic>?, nativeDelays: UnsafePointer<cs_osdi_delay_value>?,
                  evaluator: OpaquePointer, facts: OSDIEvaluationFacts) {
        self.f = f; self.q = q; self.g = g; self.c = c
        self.entryConductances = entryConductances; self.entryCapacitances = entryCapacitances; self.nextState = nextState
        self.noiseDensities = noiseDensities; self.maximumTimestep = maximumTimestep
        self.outcomes = outcomes; self.resistiveLimitingCorrections = resistiveLimitingCorrections
        self.reactiveLimitingCorrections = reactiveLimitingCorrections; self.diagnosticCount = diagnosticCount
        self.nativeDiagnostics = nativeDiagnostics; self.nativeDelays = nativeDelays
        self.evaluator = evaluator; self.facts = facts
    }

    /// Copies one diagnostic only when the consumer requests it.
    public func diagnostic(at index: Int) throws(OSDIError) -> OSDIDiagnostic {
        guard index >= 0, index < diagnosticCount, let nativeDiagnostics else { throw .invalidRange }
        let diagnostic = nativeDiagnostics[index]
        return OSDIDiagnostic(level: diagnostic.level,
            message: try OSDINativeText.copy(diagnostic.message, maximumBytes: facts.limits.maximumDiagnosticBytes))
    }

    /// Returns the value of an entry of `OSDIPreparedModel.operatingPointMetadata`.
    ///
    /// A real value can be nonfinite, because it takes no part in the circuit equations.
    ///
    /// - Throws: A native issue if the context did not request the operating point.
    public func operatingPointValue(at index: Int) throws(OSDIError) -> OSDIParameterValue {
        guard facts.operatingPoints.indices.contains(index) else { throw .invalidRange }
        let evaluator = evaluator
        return try OSDINativeValue.copy(facts.operatingPoints[index], maximumStringBytes: facts.limits.maximumStringBytes) { element, value, error in
            cs_osdi_evaluator_operating_point(evaluator, UInt32(index), element, &value, &error)
        }
    }

    /// Returns the delay of an entry of `OSDIPreparedTopology.delays`.
    public func delay(at index: Int) throws(OSDIError) -> OSDIDelayValue {
        guard facts.topology.delays.indices.contains(index), let nativeDelays else { throw .invalidRange }
        let value = nativeDelays[index]
        return OSDIDelayValue(delaySeconds: value.delay,
            maximumDelaySeconds: facts.topology.delays[index].hasMaximumDelay ? value.maximum : nil)
    }

    /// Returns the frequency law of a source, or `nil` for a table source, which has none.
    ///
    /// - Throws: A native issue if this is not a noise evaluation or a value is nonfinite.
    public func noiseParameters(at index: Int) throws(OSDIError) -> OSDINoiseParameters? {
        guard facts.noiseSources.indices.contains(index) else { throw .invalidRange }
        if facts.noiseSources[index].kind == .table { return nil }
        var power = 0.0, exponent = 0.0, error = cs_osdi_error()
        guard cs_osdi_evaluator_noise_parameters(evaluator, UInt32(index), &power, &exponent, &error) == 0 else {
            throw .native(NativeIssueBridge.issue(error))
        }
        return OSDINoiseParameters(power: power, exponent: exponent)
    }
}
