/// The parts of a Jacobian position that the model declares.
public struct OSDIJacobianStructure: OptionSet, Sendable, Equatable {
    /// The flags with the bit positions of the OSDI ABI.
    public let rawValue: UInt32

    /// Creates a set from flags with the bit positions of the OSDI ABI.
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    /// The resistive derivative does not depend on the unknowns. It is zero without `resistive`.
    public static let resistiveConstant = Self(rawValue: 1)
    /// The reactive derivative does not depend on the unknowns. It is zero without `reactive`.
    public static let reactiveConstant = Self(rawValue: 2)
    /// The position has a resistive derivative.
    public static let resistive = Self(rawValue: 4)
    /// The position has a reactive derivative.
    public static let reactive = Self(rawValue: 8)
}
