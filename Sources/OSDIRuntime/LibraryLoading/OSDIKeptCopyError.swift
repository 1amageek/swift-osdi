/// The reason why a kept model file cannot be loaded.
public struct OSDIKeptCopyError: Error, Sendable, Equatable {
    /// The property that failed.
    public enum Reason: Sendable, Equatable {
        case notRegularFile
        case ownedByAnotherUser
        case writable
        case contentMismatch
    }

    /// The absolute path of the refused file.
    public let path: String
    public let reason: Reason
}
