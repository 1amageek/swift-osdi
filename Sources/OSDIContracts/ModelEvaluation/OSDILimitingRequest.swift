/// The use of the model's limit functions during one evaluation.
public enum OSDILimitingRequest: UInt32, Sendable, Equatable {
    /// The model uses the unknowns without a change.
    case disabled = 0
    /// Each limit function returns its start value and ignores the previous state.
    case initializing = 1
    /// Each limit function compares the unknowns with the previous state.
    case enabled = 2
}
