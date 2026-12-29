/// A position of a prepared Jacobian that can have a nonzero value.
public struct OSDIJacobianEntry: Sendable, Equatable {
    /// The raw node whose residual is differentiated.
    public let equationNodeIndex: Int
    /// The raw node whose unknown changes.
    public let unknownNodeIndex: Int

    /// Creates a position from two raw node indices.
    public init(equationNodeIndex: Int, unknownNodeIndex: Int) throws(OSDIContractError) {
        guard equationNodeIndex >= 0, unknownNodeIndex >= 0 else { throw .invalidTopology }
        self.equationNodeIndex = equationNodeIndex
        self.unknownNodeIndex = unknownNodeIndex
    }
}
