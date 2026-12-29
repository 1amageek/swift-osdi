/// The form in which an evaluation returns the Jacobian of a model.
public enum OSDIJacobianLayout: UInt32, Sendable, Equatable {
    /// Full row-major matrices, and the values of the prepared entries.
    case matrices = 0
    /// Only the values of the prepared entries.
    case entries = 1
}
