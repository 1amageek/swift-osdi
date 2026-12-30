import COSDI
import OSDIContracts

/// Copied parameter metadata of one descriptor, shared by the models prepared from it.
internal final class OSDIParameterCatalog: Sendable {
    /// An ordered run of fixed-width values or one value requiring an element borrow.
    enum Read: Sendable {
        case numeric(Range<Int>)
        case individual(Int)
    }

    let parameters: [OSDIParameterInfo]
    let operatingPoints: [OSDIParameterInfo]
    let reads: [Read]
    let resolvedCount: Int
    let longestTextByteCount: UInt64

    init(library: OpaquePointer, descriptor: OSDIDescriptorInfo, maximumStringBytes: UInt64) throws(OSDIError) {
        let (count, overflow) = descriptor.parameterCount.addingReportingOverflow(descriptor.operatingPointCount)
        let (resolved, countOverflow) = descriptor.parameterCount.addingReportingOverflow(descriptor.instanceParameterCount)
        guard !overflow, !countOverflow else { throw .resourceLimit }
        guard descriptor.instanceParameterCount <= descriptor.parameterCount else { throw .invalidRange }
        resolvedCount = resolved
        var plan: [Read] = []
        var runStart = 0
        var error = cs_osdi_error(), longest: UInt64 = 0
        func text(_ value: cs_osdi_string_view) throws(OSDIError) -> String {
            longest = max(longest, value.length)
            return try OSDINativeText.copy(value, maximumBytes: maximumStringBytes)
        }
        var metadata: [OSDIParameterInfo] = []; metadata.reserveCapacity(count)
        for index in 0..<count {
            var parameter = cs_osdi_parameter_info_record()
            guard cs_osdi_parameter_info(library, UInt32(descriptor.index), UInt32(index), &parameter, &error) == 0 else {
                throw .native(NativeIssueBridge.issue(error))
            }
            guard let rawKind = Int32(exactly: parameter.kind), let kind = OSDIParameterKind(rawValue: rawKind),
                  let rawType = Int32(exactly: parameter.value_type), let type = OSDIParameterType(rawValue: rawType) else { throw .invalidRange }
            let expected: OSDIParameterKind = index < descriptor.instanceParameterCount ? .instance
                : index < descriptor.parameterCount ? .model : .operatingPoint
            guard kind == expected else { throw .invalidRange }
            if index < descriptor.parameterCount, parameter.array_length != 0 || type == .string {
                if runStart < index { plan.append(.numeric(runStart..<index)) }
                plan.append(.individual(index))
                runStart = index + 1
            }
            var names = [try text(parameter.name)]
            for alias in 0..<parameter.alias_count {
                var name = cs_osdi_string_view()
                guard cs_osdi_parameter_alias(library, UInt32(descriptor.index), UInt32(index), alias, &name, &error) == 0 else {
                    throw .native(NativeIssueBridge.issue(error))
                }
                names.append(try text(name))
            }
            let description = try text(parameter.description), units = try text(parameter.units)
            do {
                metadata.append(try OSDIParameterInfo(index: index, names: names, kind: kind, type: type,
                    arrayLength: Int(parameter.array_length), description: description, units: units))
            } catch { throw .contract(error) }
        }
        if runStart < descriptor.parameterCount { plan.append(.numeric(runStart..<descriptor.parameterCount)) }
        reads = plan
        parameters = metadata
        operatingPoints = Array(metadata.suffix(descriptor.operatingPointCount))
        longestTextByteCount = longest
    }
}
