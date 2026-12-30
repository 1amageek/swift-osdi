/// Explicit native phase, absolute seconds, optional frequency in hertz and requested options.
public struct OSDIEvaluationContext: Sendable, Equatable {
    public let mode: OSDIEvaluationMode
    public let timeSeconds: Double
    public let noiseFrequencyHz: Double?
    /// The use of the model's limit functions.
    public let limiting: OSDILimitingRequest
    /// `true` if the model calculates its operating-point values.
    public let includesOperatingPoint: Bool
    /// `true` if `analysis("nodeset")` holds in the model.
    public let isNodeset: Bool

    /// A static evaluation at time zero without options.
    public static let dc = Self()

    private init() { mode = .dc; timeSeconds = 0; noiseFrequencyHz = nil
        limiting = .disabled; includesOperatingPoint = false; isNodeset = false }

    /// Creates a context.
    ///
    /// - Throws: `OSDIContractError.invalidEvaluationContext` if a value does not belong to `mode`.
    ///   Only `.dc` and `.transientInitialization` accept the nodeset condition.
    public init(mode: OSDIEvaluationMode, timeSeconds: Double,
                noiseFrequencyHz: Double? = nil,
                limiting: OSDILimitingRequest = .disabled,
                includesOperatingPoint: Bool = false,
                isNodeset: Bool = false) throws(OSDIContractError) {
        guard timeSeconds.isFinite, timeSeconds >= 0,
              mode == .transient || timeSeconds == 0,
              !isNodeset || mode == .dc || mode == .transientInitialization else { throw .invalidEvaluationContext }
        if mode == .noise {
            guard let noiseFrequencyHz, noiseFrequencyHz.isFinite, noiseFrequencyHz > 0 else {
                throw .invalidEvaluationContext
            }
        } else if noiseFrequencyHz != nil { throw .invalidEvaluationContext }
        self.mode = mode; self.timeSeconds = timeSeconds; self.noiseFrequencyHz = noiseFrequencyHz
        self.limiting = limiting; self.includesOperatingPoint = includesOperatingPoint; self.isNodeset = isNodeset
    }
}
