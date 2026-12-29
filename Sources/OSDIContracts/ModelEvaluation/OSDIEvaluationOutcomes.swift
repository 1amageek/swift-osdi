/// What a model reported in addition to its values. Several outcomes can occur together.
public struct OSDIEvaluationOutcomes: OptionSet, Sendable, Equatable {
    /// The flags with the bit positions of the OSDI ABI.
    public let rawValue: UInt32

    /// Creates a set from flags with the bit positions of the OSDI ABI.
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    /// The model used a value different from an unknown, or announced a discontinuity.
    public static let limited = Self(rawValue: 1)
    /// The model asked the simulator to finish (`$finish`).
    public static let finishRequested = Self(rawValue: 4)
    /// The model asked the simulator to stop (`$stop`).
    public static let stopRequested = Self(rawValue: 8)
}
