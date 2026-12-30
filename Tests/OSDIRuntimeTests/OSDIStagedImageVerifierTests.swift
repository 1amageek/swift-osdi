import CircuiteFoundation
import CircuiteFoundationFileSystem
import CircuiteFoundationFoundation
import Darwin
import Foundation
import OSDIRuntime
import Testing

/// Compares private verification with the independent external file referencer.
@Suite(.timeLimit(.minutes(1)))
struct OSDIStagedImageVerifierTests {
    private func reference(_ file: URL) throws -> ArtifactReference {
        let locator = ArtifactLocator(location: try ArtifactLocation(fileURL: file),
                                      role: .input, kind: .model, format: .raw)
        return try LocalArtifactReferencer().reference(locator)
    }

    @Test func stagedVerificationCoversEveryByteAndCancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let file = root.appendingPathComponent("staged.osdi")
        let size = OSDIStagedImageVerifier.chunkBytes
        for count in [1, size - 1, size, size + 1, 2 * size + 13] {
            var data = Data(repeating: 42, count: count)
            try data.write(to: file, options: .atomic)
            let expected = try reference(file)
            try protect(file)
            try OSDIStagedImageVerifier.verify(file, reference: expected)
            let cancelled = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try OSDIStagedImageVerifier.verify(file, reference: expected)
            }
            do {
                try await cancelled.value
                Issue.record("Cancelled image admitted")
            } catch OSDIError.cancelled {}
            for index in Set([0, count / 2, count - 1]) {
                data[index] ^= 1
                try data.write(to: file, options: .atomic)
                try protect(file)
                try expectMismatch(file, expected)
                data[index] ^= 1
            }
            try data.dropLast().write(to: file, options: .atomic)
            try protect(file)
            try expectMismatch(file, expected)
        }
        try FileManager.default.removeItem(at: root)
    }

    private func expectMismatch(_ file: URL, _ expected: ArtifactReference) throws {
        do {
            try OSDIStagedImageVerifier.verify(file, reference: expected)
            Issue.record("Different staged bytes admitted")
        } catch OSDIError.identityMismatch {}
    }

    private func protect(_ file: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: file.path)
    }

    /// Isolates the two staged verification paths from dyld and source referencing.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OSDI_VERIFIER_IMAGES"] != nil))
    func compareStagedVerificationOnModelCopies() throws {
        let directory = try #require(ProcessInfo.processInfo.environment["OSDI_VERIFIER_IMAGES"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        for family in ["bsim", "cmg", "img", "soi101"] {
            let file = root.appendingPathComponent(family + ".osdi")
            try FileManager.default.copyItem(at: URL(fileURLWithPath: directory).appendingPathComponent(file.lastPathComponent), to: file)
            try protect(file)
            let expected = try reference(file)
            var previous = [UInt64](), current = [UInt64]()
            for turn in 0..<32 {
                for original in [turn.isMultiple(of: 2), !turn.isMultiple(of: 2)] {
                    let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                    if original {
                        let observed = try reference(file)
                        guard observed.id == expected.id else { throw OSDIError.identityMismatch }
                        previous.append(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start)
                    } else {
                        try OSDIStagedImageVerifier.verify(file, reference: expected)
                        current.append(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start)
                    }
                }
            }
            print("VERIFY", family, previous, current)
        }
        try FileManager.default.removeItem(at: root)
    }
}
