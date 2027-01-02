import Darwin
import Foundation
import OSDIRuntime

/// A caller-selected lifetime for model files shared by independent commands.
struct OSDIImageDirectory {
    enum Failure: Error {
        case expectedPrivateDirectory
        case outputInsideImageDirectory
        case conflictingPrecisionDirectory
    }

    /// An existing private directory selected by the caller, or the normal private-load policy.
    private let directory: URL?

    /// Extracts the optional storage argument without changing any request bytes.
    init(arguments: inout [String]) throws(Failure) {
        guard arguments.count == 6, arguments[4] == "--image-directory" else {
            directory = nil
            return
        }
        let path = arguments[5]
        guard path.hasPrefix("/") else { throw .expectedPrivateDirectory }
        let location = URL(fileURLWithPath: path, isDirectory: true)
        var state = stat()
        guard location.path.withCString({ lstat($0, &state) }) == 0,
              state.st_mode & S_IFMT == S_IFDIR, state.st_uid == geteuid(),
              state.st_mode & 0o777 == 0o700 else { throw .expectedPrivateDirectory }
        let resolved = location.resolvingSymlinksInPath()
        let output = URL(fileURLWithPath: arguments[3]).deletingLastPathComponent().resolvingSymlinksInPath()
        guard !Self.contains(output, in: resolved, identity: state) else { throw .outputInsideImageDirectory }
        directory = resolved
        arguments.removeLast(2)
    }

    /// Also recognizes alternate spellings on case-insensitive volumes.
    private static func contains(_ parent: URL, in root: URL, identity: stat) -> Bool {
        var current = parent
        while true {
            if current.path == root.path { return true }
            var state = stat()
            if current.path.withCString({ stat($0, &state) }) == 0,
               state.st_dev == identity.st_dev, state.st_ino == identity.st_ino { return true }
            let next = current.deletingLastPathComponent()
            if next.path == current.path { return false }
            current = next
        }
    }

    /// Keeps the precision request's staging policy and its private worker intact.
    func loader(stagingParent: URL? = nil, limitFunctions: [OSDILimitFunction] = []) throws(Failure)
        -> OSDINativeLibraryLoader {
        if let directory, let stagingParent, stagingParent.resolvingSymlinksInPath().path != directory.path {
            throw .conflictingPrecisionDirectory
        }
        return OSDINativeLibraryLoader(
            stagingParentDirectory: directory ?? stagingParent ?? FileManager.default.temporaryDirectory,
            stagedCopyRetention: directory == nil ? .untilClose : .kept, limitFunctions: limitFunctions)
    }
}
