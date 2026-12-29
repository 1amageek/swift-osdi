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
    public let modelFlags: UInt32
    public let diagnosticCount: Int
    private let nativeDiagnostics: UnsafePointer<cs_osdi_diagnostic>?
    private let maximumDiagnosticBytes: UInt64

    @_lifetime(copy f, copy q, copy g, copy c, copy entryConductances, copy entryCapacitances, copy nextState, copy noiseDensities)
    internal init(f: Span<Double>, q: Span<Double>, g: Span<Double>, c: Span<Double>,
                  entryConductances: Span<Double>, entryCapacitances: Span<Double>,
                  nextState: Span<Double>, noiseDensities: Span<Double>, maximumTimestep: Double?, modelFlags: UInt32, diagnosticCount: Int,
                  nativeDiagnostics: UnsafePointer<cs_osdi_diagnostic>?, maximumDiagnosticBytes: UInt64) {
        self.f = f; self.q = q; self.g = g; self.c = c
        self.entryConductances = entryConductances; self.entryCapacitances = entryCapacitances; self.nextState = nextState
        self.noiseDensities = noiseDensities; self.maximumTimestep = maximumTimestep
        self.modelFlags = modelFlags; self.diagnosticCount = diagnosticCount
        self.nativeDiagnostics = nativeDiagnostics; self.maximumDiagnosticBytes = maximumDiagnosticBytes
    }

    /// Copies one diagnostic only when the consumer requests it.
    public func diagnostic(at index: Int) throws(OSDIError) -> OSDIDiagnostic {
        guard index >= 0, index < diagnosticCount, let nativeDiagnostics else { throw .invalidRange }
        let diagnostic = nativeDiagnostics[index]
        return OSDIDiagnostic(level: diagnostic.level,
            message: try OSDINativeText.copy(diagnostic.message, maximumBytes: maximumDiagnosticBytes))
    }
}
