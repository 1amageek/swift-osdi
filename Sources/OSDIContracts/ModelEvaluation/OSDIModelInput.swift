/// A voltage or flow that the equations of the model read. A nil negative node denotes ground.
public struct OSDIModelInput: Sendable, Equatable {
    /// The raw node at the positive side.
    public let positiveNodeIndex: Int
    /// The raw node at the negative side.
    public let negativeNodeIndex: Int?

    /// Creates an input from raw node indices.
    public init(positiveNodeIndex: Int, negativeNodeIndex: Int?) throws(OSDIContractError) {
        guard positiveNodeIndex >= 0, negativeNodeIndex.map({ $0 >= 0 }) ?? true else { throw .invalidTopology }
        self.positiveNodeIndex = positiveNodeIndex
        self.negativeNodeIndex = negativeNodeIndex
    }
}
