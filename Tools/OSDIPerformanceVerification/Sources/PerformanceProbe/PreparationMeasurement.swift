import Darwin
import DirectABI
import Foundation
import OSDIContracts
import OSDIRuntime

/// One process, one image and one first evaluation before repeated preparations.
struct PreparationMeasurement: Encodable {
    let descriptor: String
    /// The index used by both the SDK and the direct callback path.
    let descriptorIndex: Int
    /// The digest from the library admitted by the SDK.
    let imageSHA256: String
    let parameterCount: Int
    let referenceNS: UInt64
    let verifiedLoadNS: UInt64
    let loadNS: UInt64
    let firstPreparationNS: UInt64
    let firstEvaluationNS: UInt64
    let throughFirstEvaluationNS: UInt64
    let firstCloseNS: UInt64
    let repeatedPreparationNS: [UInt64]
    let preparationAllocations: UInt64

    private static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    /// Measures artifact referencing, verified staging and loading in the first interval.
    static func run(path: String, keptDirectory: URL?) async throws -> Self {
        let start = now()
        let (library, referenced) = try await PerformanceProbe.load(URL(fileURLWithPath: path), keptDirectory: keptDirectory)
        let loaded = now()
        // All model lifetimes end before closing the image, including on an error.
        let result = Result { try measure(library, start: start, referenced: referenced, loaded: loaded) }
        try library.close()
        return try result.get()
    }

    private static func measure(_ library: OSDILibrary, start: UInt64, referenced: UInt64, loaded: UInt64) throws -> Self {
        let descriptor = library.descriptors[0]
        let options = try OSDIPreparationOptions(parameters: [], simulationParameters: [], temperatureKelvin: 300.15,
            connectedTerminalCount: descriptor.terminalCount,
            limits: OSDIEvaluationLimits(maximumWorkspaceBytes: 8_388_608, maximumDiagnosticCount: 256,
                                         maximumDiagnosticBytes: 65_536, maximumStringBytes: 65_536))
        let begin = now()
        var first = try library.makeModel(descriptorIndex: 0, options: options)
        let prepared = now()
        let unknowns = [0.7] + [Double](repeating: 0, count: first.topology.activeUnknownCount - 1)
        let previous = [Double](repeating: 0, count: first.topology.stateCount)
        let context = try OSDIEvaluationContext(mode: .transient, timeSeconds: 0)
        let ready = now()
        let sample = try first.evaluate(context, unknowns: unknowns.span, previousState: previous.span) { $0.f[0] }
        let evaluated = now()
        first.close()
        let closed = now()
        guard sample.isFinite, first.resolvedParameters.count == descriptor.parameterCount + descriptor.instanceParameterCount
        else { throw PerformanceProbe.Failure(detail: "Missing result or parameter") }

        var samples: [UInt64] = []
        for _ in 0..<31 {
            let before = now()
            var model = try library.makeModel(descriptorIndex: 0, options: options)
            let after = now()
            model.close()
            samples.append(after - before)
        }
        allocation_count_start()
        var counted = try library.makeModel(descriptorIndex: 0, options: options)
        let allocations = allocation_count_stop()
        counted.close()
        guard allocations > 0, counted.resolvedParameters == first.resolvedParameters,
              counted.topology == first.topology, counted.jacobianEntries == first.jacobianEntries else {
            throw PerformanceProbe.Failure(detail: "Invalid allocation counter or inconsistent preparation")
        }
        return Self(descriptor: descriptor.name, descriptorIndex: descriptor.index,
                    imageSHA256: library.reference.digest.hexadecimalValue, parameterCount: first.resolvedParameters.count,
                    referenceNS: referenced - start, verifiedLoadNS: loaded - referenced,
                    loadNS: loaded - start, firstPreparationNS: prepared - begin, firstEvaluationNS: evaluated - ready,
                    throughFirstEvaluationNS: evaluated - start, firstCloseNS: closed - evaluated,
                    repeatedPreparationNS: samples, preparationAllocations: allocations)
    }
}
