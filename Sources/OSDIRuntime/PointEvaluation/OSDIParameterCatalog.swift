import COSDI
import OSDIContracts

/// Copied parameter metadata of one descriptor, shared by the models prepared from it.
internal struct OSDIParameterCatalog: Sendable {
    let parameters: [OSDIParameterInfo]
    let longestTextByteCount: UInt64

    init(library: OpaquePointer, descriptor: OSDIDescriptorInfo, maximumStringBytes: UInt64) throws(OSDIError) {
        let (count, overflow) = descriptor.parameterCount.addingReportingOverflow(descriptor.operatingPointCount)
        guard !overflow else { throw .resourceLimit }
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
        parameters = metadata; longestTextByteCount = longest
    }
}
