import Foundation

/// A verified native file and the private directory that is removed after unload.
internal struct OSDIStagedImage {
    let file: URL
    /// `nil` for a kept file, which outlives the library.
    let removableDirectory: URL?
}
