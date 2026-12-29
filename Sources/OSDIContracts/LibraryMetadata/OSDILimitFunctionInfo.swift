/// A limit function that the models of a library call through `$limit`.
public struct OSDILimitFunctionInfo: Sendable, Equatable {
    public let name: String
    /// The number of arguments after the new and the old value.
    public let argumentCount: Int

    /// Creates the description of a required limit function.
    public init(name: String, argumentCount: Int) throws(OSDIContractError) {
        guard !name.isEmpty, argumentCount >= 0 else { throw .invalidDescriptor }
        self.name = name
        self.argumentCount = argumentCount
    }
}
