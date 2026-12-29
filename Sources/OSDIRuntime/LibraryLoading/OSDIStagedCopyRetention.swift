/// The lifetime of the private file from which a library is loaded.
public enum OSDIStagedCopyRetention: Sendable, Equatable {
    /// Closing the library removes the file.
    case untilClose
    /// The file stays in the staging directory and serves later loads of the same content.
    ///
    /// Each load still reads and verifies the source, and verifies the kept file before it is opened.
    case kept
}
