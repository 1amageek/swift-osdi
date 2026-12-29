/// A position of a prepared Jacobian that can have a nonzero value.
public struct OSDIJacobianEntry: Sendable, Equatable {
    /// The raw node whose residual is differentiated.
    public let equationNodeIndex: Int
    /// The raw node whose unknown changes.
    public let unknownNodeIndex: Int
    /// The declared parts of this position.
    public let structure: OSDIJacobianStructure

    /// Creates a position from two raw node indices and its declared parts.
    public init(equationNodeIndex: Int, unknownNodeIndex: Int, structure: OSDIJacobianStructure) throws(OSDIContractError) {
        guard equationNodeIndex >= 0, unknownNodeIndex >= 0 else { throw .invalidTopology }
        self.equationNodeIndex = equationNodeIndex
        self.unknownNodeIndex = unknownNodeIndex
        self.structure = structure
    }
}
