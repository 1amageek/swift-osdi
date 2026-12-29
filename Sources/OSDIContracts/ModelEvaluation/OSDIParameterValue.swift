/// A scalar or an array with one element type.
public enum OSDIParameterValue: Sendable, Equatable {
    case real(Double)
    case integer(Int32)
    case string(String)
    case realArray([Double])
    case integerArray([Int32])
    case stringArray([String])

    /// The type of the scalar or of each element.
    public var type: OSDIParameterType {
        switch self {
        case .real, .realArray: .real
        case .integer, .integerArray: .integer
        case .string, .stringArray: .string
        }
    }

    /// The number of array elements, or zero for a scalar.
    public var arrayLength: Int {
        switch self {
        case .real, .integer, .string: 0
        case .realArray(let values): values.count
        case .integerArray(let values): values.count
        case .stringArray(let values): values.count
        }
    }

    /// `true` if every real is finite, no string contains NUL and an array is not empty.
    internal var isValid: Bool {
        switch self {
        case .real(let value): value.isFinite
        case .integer: true
        case .string(let value): !value.utf8.contains(0)
        case .realArray(let values): !values.isEmpty && values.allSatisfy(\.isFinite)
        case .integerArray(let values): !values.isEmpty
        case .stringArray(let values): !values.isEmpty && values.allSatisfy { !$0.utf8.contains(0) }
        }
    }
}
