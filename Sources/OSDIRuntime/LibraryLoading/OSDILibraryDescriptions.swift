import COSDI
import OSDIContracts

/// Copies the tables that a library shares between its descriptors.
internal struct OSDILibraryDescriptions {
    let limitFunctions: [OSDILimitFunctionInfo]
    let natures: [OSDINature]
    let disciplines: [OSDIDiscipline]

    init(library: OpaquePointer, maximumTextBytes: UInt64) throws(OSDIError) {
        var tables = cs_osdi_library_tables()
        cs_osdi_library_tables_info(library, &tables)
        var error = cs_osdi_error()
        func check(_ status: Int32) throws(OSDIError) {
            guard status == 0 else { throw .native(NativeIssueBridge.issue(error)) }
        }
        func text(_ value: cs_osdi_string_view) throws(OSDIError) -> String {
            try OSDINativeText.copy(value, maximumBytes: maximumTextBytes)
        }
        func natureIndex(_ value: UInt32) -> Int? { value == UInt32.max ? nil : Int(value) }
        func attributes(_ start: UInt32, _ count: UInt32) throws(OSDIError) -> [OSDIAttribute] {
            var result: [OSDIAttribute] = []; result.reserveCapacity(Int(count))
            for offset in 0..<count {
                var name = cs_osdi_string_view(), value = cs_osdi_value()
                try check(cs_osdi_attribute_at(library, start + offset, &name, &value, &error))
                let copied: OSDIParameterValue
                switch value.value_type {
                case 0: copied = .real(value.real_value)
                case 1: copied = .integer(value.integer_value)
                case 2: copied = .string(try text(value.string_value))
                default: throw .invalidRange
                }
                let attributeName = try text(name)
                do { result.append(try OSDIAttribute(name: attributeName, value: copied)) } catch { throw .contract(error) }
            }
            return result
        }
        var functions: [OSDILimitFunctionInfo] = []
        for index in 0..<tables.limit_functions {
            var info = cs_osdi_limit_function_info()
            try check(cs_osdi_limit_function_at(library, index, &info, &error))
            let name = try text(info.name)
            do { functions.append(try OSDILimitFunctionInfo(name: name, argumentCount: Int(info.argument_count))) }
            catch { throw .contract(error) }
        }
        var natures: [OSDINature] = []
        for index in 0..<tables.natures {
            var record = cs_osdi_nature_record()
            try check(cs_osdi_nature_at(library, index, &record, &error))
            let name = try text(record.name), values = try attributes(record.attribute_start, record.attribute_count)
            do {
                natures.append(try OSDINature(name: name, parent: OSDINatureReference(kind: record.parent_kind, index: record.parent),
                    derivativeNatureIndex: natureIndex(record.derivative), integralNatureIndex: natureIndex(record.integral),
                    attributes: values))
            } catch { throw .contract(error) }
        }
        var disciplines: [OSDIDiscipline] = []
        for index in 0..<tables.disciplines {
            var record = cs_osdi_discipline_record()
            try check(cs_osdi_discipline_at(library, index, &record, &error))
            guard let domain = OSDIDisciplineDomain(rawValue: record.domain) else { throw .invalidRange }
            let name = try text(record.name)
            // The native validation proved that the three consecutive ranges exist.
            let potentialStart = record.attribute_start &+ record.flow_attribute_count
            let flow = try attributes(record.attribute_start, record.flow_attribute_count)
            let potential = try attributes(potentialStart, record.potential_attribute_count)
            let user = try attributes(potentialStart &+ record.potential_attribute_count, record.user_attribute_count)
            do {
                disciplines.append(try OSDIDiscipline(name: name, flowNatureIndex: natureIndex(record.flow),
                    potentialNatureIndex: natureIndex(record.potential), domain: domain,
                    flowAttributes: flow, potentialAttributes: potential, userAttributes: user))
            } catch { throw .contract(error) }
        }
        limitFunctions = functions; self.natures = natures; self.disciplines = disciplines
    }
}
