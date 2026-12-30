import OSDIContracts
import OSDIRuntime
import Testing

/// Expands the entries of a model to the row-major matrix that the independent references hold.
struct JacobianPositions {
    private let entries: [OSDIJacobianEntry]
    private let nodeCount: Int

    init(_ model: borrowing OSDIPreparedModel) {
        entries = model.jacobianEntries
        nodeCount = model.topology.nodes.count
    }

    /// Returns a matrix that is zero at every position without an entry.
    func matrix(_ values: borrowing Span<Double>) -> [Double] {
        #expect(values.count == entries.count)
        var result = Array(repeating: 0.0, count: nodeCount * nodeCount)
        for index in 0..<min(values.count, entries.count) {
            result[entries[index].equationNodeIndex * nodeCount + entries[index].unknownNodeIndex] = values[index]
        }
        return result
    }
}
