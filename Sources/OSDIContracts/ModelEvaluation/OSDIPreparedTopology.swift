/// Dense active unknowns include every internal variable surviving setup-time collapse.
public struct OSDIPreparedTopology: Sendable, Equatable {
    public let nodes: [OSDINodeInfo]
    public let activeUnknownCount: Int
    public let stateCount: Int
    /// The voltages and flows that the equations read.
    public let inputs: [OSDIModelInput]
    /// The delayed waveforms, whose output rows the caller owns.
    public let delays: [OSDIDelayInfo]

    public init(nodes: [OSDINodeInfo], activeUnknownCount: Int, stateCount: Int,
                inputs: [OSDIModelInput] = [], delays: [OSDIDelayInfo] = []) throws(OSDIContractError) {
        guard activeUnknownCount >= 0, activeUnknownCount <= nodes.count, stateCount >= 0 else {
            throw .invalidTopology
        }
        var active = Set<Int>()
        for (index, node) in nodes.enumerated() {
            guard node.index == index else { throw .invalidTopology }
            if let coordinate = node.activeUnknownIndex {
                guard coordinate < activeUnknownCount else { throw .invalidTopology }
                active.insert(coordinate)
            }
        }
        guard active.count == activeUnknownCount else { throw .invalidTopology }
        for input in inputs + delays.map(\.input) {
            guard input.positiveNodeIndex < nodes.count, input.negativeNodeIndex.map({ $0 < nodes.count }) ?? true else {
                throw .invalidTopology
            }
        }
        guard delays.allSatisfy({ $0.outputNodeIndex < nodes.count }) else { throw .invalidTopology }
        self.inputs = inputs; self.delays = delays
        self.nodes = nodes
        self.activeUnknownCount = activeUnknownCount
        self.stateCount = stateCount
    }
}
