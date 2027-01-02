import CircuiteFoundation
import CircuiteFoundationCrypto
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Checks the protected file independently of the source's final receipt.
package enum OSDIStagedImageVerifier {
    /// Bounds the managed read buffer regardless of the artifact size.
    package static let chunkBytes = 1_048_576

    /// Finishes checking and closing the file before the caller can use its path.
    package static func verify(_ file: URL, reference: ArtifactReference) throws(OSDIError) {
        _ = try verifiedGeneration(file, reference: reference)
    }

    /// An immutable file identity observed through the verified descriptor and the final name.
    struct Generation: Sendable {
        fileprivate let observed: stat

        /// Rechecks the verified name after joining a concurrent source session.
        func matches(_ current: stat) -> Bool {
            OSDIStagedImageVerifier.matches(observed, current)
                && OSDIStagedImageVerifier.sameChangeTime(observed, current)
        }

        /// The link-based publisher may have just removed its private name.
        func lostPublicationLink(_ current: stat) -> Bool {
            observed.st_nlink > 1 && current.st_nlink < observed.st_nlink
                && OSDIStagedImageVerifier.matches(observed, current)
        }
    }

    /// Returns evidence only after closing the verified descriptor successfully.
    static func verifiedGeneration(_ file: URL, reference: ArtifactReference) throws(OSDIError) -> Generation {
        guard reference.digest.algorithm == .sha256 else { throw .unsupportedDigest }
        guard reference.byteCount > 0 else { throw .invalidRange }
        guard !Task.isCancelled else { throw .cancelled }
        let path = file.path
        let fd = path.withCString { open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK) }
        guard fd >= 0 else { throw .io(operation: "openStagedImage", code: errno) }
        let result: Result<Generation, OSDIError>
        do { result = .success(try check(fd, path: path, reference: reference)) }
        catch { result = .failure(error) }
        if close(fd) != 0 {
            let secondary = OSDIError.io(operation: "closeVerifiedImage", code: errno)
            if case .failure(let primary) = result { throw .cleanup(primary: primary, secondary: secondary) }
            throw secondary
        }
        return try result.get()
    }

    /// Detects changes even when a writer restores the modification date.
    private static func sameChangeTime(_ before: stat, _ after: stat) -> Bool {
        #if canImport(Darwin)
        let a = before.st_ctimespec, b = after.st_ctimespec
        #else
        let a = before.st_ctim, b = after.st_ctim
        #endif
        return a.tv_sec == b.tv_sec && a.tv_nsec == b.tv_nsec
    }

    /// Compares the identity observed before and after reading the descriptor.
    private static func matches(_ before: stat, _ after: stat) -> Bool {
        #if canImport(Darwin)
        let a = before.st_mtimespec, b = after.st_mtimespec
        #else
        let a = before.st_mtim, b = after.st_mtim
        #endif
        return before.st_dev == after.st_dev && before.st_ino == after.st_ino &&
            before.st_size == after.st_size && before.st_mode == after.st_mode &&
            before.st_uid == after.st_uid && a.tv_sec == b.tv_sec && a.tv_nsec == b.tv_nsec
    }

    /// Requires the same protected regular file for the entire read and at the final name.
    private static func check(_ fd: Int32, path: String, reference: ArtifactReference) throws(OSDIError) -> Generation {
        var before = stat(), after = stat(), named = stat()
        guard fstat(fd, &before) == 0 else { throw .io(operation: "inspectStagedImage", code: errno) }
        guard before.st_mode & S_IFMT == S_IFREG, before.st_mode & 0o222 == 0,
              before.st_uid == geteuid(), UInt64(exactly: before.st_size) == reference.byteCount else {
            throw .identityMismatch
        }
        let result = try digest(fd, count: reference.byteCount)
        guard result.totalByteCount == reference.byteCount, result.digest == reference.digest else {
            throw .identityMismatch
        }
        guard fstat(fd, &after) == 0, path.withCString({ lstat($0, &named) }) == 0 else {
            throw .io(operation: "recheckStagedImage", code: errno)
        }
        guard matches(before, after), matches(after, named) else { throw .identityMismatch }
        guard !Task.isCancelled else { throw .cancelled }
        // Include the entire hash interval in the later change-time check.
        return Generation(observed: before)
    }

    /// Feeds one exclusively owned buffer to the existing synchronous digest session.
    private static func digest(_ fd: Int32, count: UInt64) throws(OSDIError) -> ContentDigestResult {
        let capacity = min(UInt64(chunkBytes), count)
        var failure: OSDIError?
        do {
            let limits = try ContentDigestSessionLimits(maximumChunkByteCount: capacity,
                maximumTotalByteCount: count, maximumUpdateCount: 1 + (count - 1) / capacity)
            return try SHA256ContentDigester().digest(using: .sha256, limits: limits) {
                (lease: borrowing ContentDigestUpdateLease) throws(ContentDigestError) in
                var bytes = [UInt8](repeating: 0, count: Int(capacity))
                var remaining = count
                while remaining > 0 {
                    let length = Int(min(remaining, capacity))
                    if length < bytes.count { bytes.removeLast(bytes.count - length) }
                    // Only the initialized UInt8 suffix is lent to read. Neither the
                    // descriptor nor the address escapes this synchronous operation.
                    var offset = 0
                    while offset < length {
                        if Task.isCancelled {
                            failure = .cancelled
                            throw .backendUpdateFailed(reason: "Staged verification cancelled")
                        }
                        let amount = bytes.withUnsafeMutableBytes { buffer in
                            read(fd, buffer.baseAddress!.advanced(by: offset), length - offset)
                        }
                        if amount < 0 && errno == EINTR { continue }
                        guard amount > 0 else {
                            failure = amount == 0 ? .identityMismatch : .io(operation: "readStagedImage", code: errno)
                            throw .backendUpdateFailed(reason: "Incomplete staged image")
                        }
                        offset += amount
                    }
                    try lease.update(bytes)
                    remaining -= UInt64(length)
                }
            }
        } catch {
            if let failure { throw failure }
            throw .host(operation: "verifyStagedArtifact", underlying: error)
        }
    }
}
