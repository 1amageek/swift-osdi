/// A named scalar of a nature or a discipline, such as `abstol` or `units`.
public struct OSDIAttribute: Sendable, Equatable {
    public let name: String
    public let value: OSDIParameterValue

    /// Creates an attribute with a scalar value.
    public init(name: String, value: OSDIParameterValue) throws(OSDIContractError) {
        guard !name.isEmpty, value.arrayLength == 0 else { throw .invalidDescriptor }
        self.name = name
        self.value = value
    }
}
