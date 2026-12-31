import CircuiteFoundation
import CircuiteFoundationCrypto
import CircuiteFoundationFileSystem
import CircuiteFoundationFoundation
import Darwin
import DirectABI
import Foundation
import OSDIContracts
import OSDIRuntime

/// Prints, for each library path, the time that the SDK adds to one evaluation and its allocations.
@main enum PerformanceProbe {
    struct Failure: Error { let detail: String }
    struct Report: Codable {
        let library: String
        let descriptor: String
        /// The index used by both the SDK and the direct callback path.
        let descriptorIndex: Int
        /// The digest from the library admitted by the SDK.
        let imageSHA256: String
        let roundCount: Int
        let evaluationsPerRound: Int
        let directMedianNanoseconds: Double
        let sdkMedianNanoseconds: Double
        let addedNanoseconds: Double
        let allocations: UInt64
        /// The allocations of a run with one deliberate allocation, which proves that the counter works.
        let controlAllocations: UInt64
    }

    static func main() async throws {
        if let mode = CommandLine.arguments.dropFirst().first,
           mode == "--preparation" || mode == "--preparation-kept" {
            let keep = mode == "--preparation-kept"
            guard CommandLine.arguments.count == (keep ? 4 : 3) else {
                throw Failure(detail: "Expected a model path and, for kept copies, a private directory")
            }
            let directory = keep ? URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true) : nil
            let result = try await PreparationMeasurement.run(path: CommandLine.arguments[2], keptDirectory: directory)
            let bytes = try JSONEncoder().encode(result)
            print(String(decoding: bytes, as: UTF8.self))
            return
        }
        var reports: [Report] = []
        for path in CommandLine.arguments.dropFirst() { reports.append(try await measure(path)) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        print(String(decoding: try encoder.encode(reports), as: UTF8.self))
    }

    static func load(_ file: URL, keptDirectory: URL? = nil)
        async throws -> (library: OSDILibrary, referencedAt: UInt64) {
        let directory = file.deletingLastPathComponent(), name = file.lastPathComponent
        let digester = SHA256ContentDigester()
        let reference = try LocalArtifactReferencer(digester: digester).reference(
            ArtifactLocator(location: ArtifactLocation(workspaceRelativePath: name), role: .input, kind: .model, format: .raw),
            relativeTo: directory)
        let referencedAt = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let rootID = try ArtifactRootID(rawValue: "performance")
        let root = try ArtifactRootCapability(rootID: rootID, directoryURL: directory, digester: digester)
        let intent = try ArtifactAccessIntent(expectedReference: reference,
            availability: .local(artifactID: reference.id, rootID: rootID, relativePath: ArtifactRelativePath(segments: [name])),
            operation: .read, budget: ArtifactAccessBudget(maximumPageByteCount: 65_536, maximumTotalByteCount: 16_777_216,
                maximumPageCount: 4096, maximumWorkUnitCount: 8192, maximumDurationNanoseconds: 5_000_000_000))
        let library = try await OSDINativeLibraryLoader(
            stagingParentDirectory: keptDirectory ?? FileManager.default.temporaryDirectory,
            stagedCopyRetention: keptDirectory == nil ? .untilClose : .kept)
            .load(intent, source: root, limits: OSDILoadLimits(maximumDescriptors: 16, maximumMetadataBytes: 16_777_216,
                                                             maximumStorageBytes: 16_777_216))
        try await root.close().wait()
        return (library, referencedAt)
    }

    static func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    static func measure(_ path: String) async throws -> Report {
        let library = try await load(URL(fileURLWithPath: path)).library
        guard let direct = direct_open(path, 300.15) else { throw Failure(detail: "Direct setup failed: \(path)") }
        defer { direct_close(direct) }
        var model = try library.makeModel(descriptorIndex: 0, options: OSDIPreparationOptions(
            parameters: [], simulationParameters: [], temperatureKelvin: 300.15,
            connectedTerminalCount: library.descriptors[0].terminalCount,
            limits: OSDIEvaluationLimits(maximumWorkspaceBytes: 8_388_608, maximumDiagnosticCount: 256,
                                         maximumDiagnosticBytes: 65_536, maximumStringBytes: 65_536)))
        let unknownCount = model.topology.activeUnknownCount
        guard Int(direct_unknowns(direct)) == unknownCount else { throw Failure(detail: "Topologies differ: \(path)") }
        let base = [0.7] + [Double](repeating: 0, count: unknownCount - 1)
        let previous = [Double](repeating: 0, count: model.topology.stateCount)
        let context = try OSDIEvaluationContext(mode: .transient, timeSeconds: 0)
        var x = base, sum = 0.0

        func run(_ count: Int) throws -> Double {
            let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            for k in 0..<count {
                x[0] = base[0] + Double(k & 7) * 1e-6
                sum = try model.evaluate(context, unknowns: x.span, previousState: previous.span) { $0.f[0] }
            }
            return Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / Double(count)
        }
        let rounds = 101, count = 2_000
        _ = try run(count); _ = direct_run(direct, base, UInt32(count))
        var sdk: [Double] = [], abi: [Double] = []
        for round in 0..<rounds {
            // The order alternates so that neither side always runs on a warmer cache.
            if round.isMultiple(of: 2) { abi.append(direct_run(direct, base, UInt32(count))); sdk.append(try run(count)) }
            else { sdk.append(try run(count)); abi.append(direct_run(direct, base, UInt32(count))) }
        }
        // Both sides must calculate the same model: compare one exact point without the offsets of the loop.
        _ = direct_run(direct, base, 1)
        let isEqual = try model.evaluate(context, unknowns: base.span, previousState: previous.span) { view in
            for index in 0..<view.f.count where view.f[index] != direct_residual(direct, UInt32(index)) { return false }
            return true
        }
        guard isEqual, sum.isFinite else { throw Failure(detail: "Results differ: \(path)") }
        allocation_count_start(); _ = try run(1_000); let allocations = allocation_count_stop()
        allocation_count_start()
        let control = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 16); control.storeBytes(of: 1, as: Int.self)
        _ = try run(1); let controlAllocations = allocation_count_stop(); control.deallocate()
        let name = library.descriptors[0].name
        model.close(); try library.close()
        return Report(library: path, descriptor: name, descriptorIndex: library.descriptors[0].index,
            imageSHA256: library.reference.digest.hexadecimalValue, roundCount: rounds, evaluationsPerRound: count,
            directMedianNanoseconds: median(abi), sdkMedianNanoseconds: median(sdk),
            addedNanoseconds: median(sdk) - median(abi), allocations: allocations, controlAllocations: controlAllocations)
    }
}
