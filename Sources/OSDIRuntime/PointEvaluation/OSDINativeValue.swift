import COSDI
import OSDIContracts

/// Copies native scalars and arrays into portable values.
internal enum OSDINativeValue {
    typealias Read = (_ element: UInt32, _ value: inout cs_osdi_value, _ error: inout cs_osdi_error) -> Int32

    /// Copies every element that `info` declares.
    static func copy(_ info: OSDIParameterInfo, maximumStringBytes: UInt64, _ read: Read) throws(OSDIError) -> OSDIParameterValue {
        func element(_ index: Int) throws(OSDIError) -> cs_osdi_value {
            var value = cs_osdi_value(), error = cs_osdi_error()
            guard read(UInt32(index), &value, &error) == 0 else { throw .native(NativeIssueBridge.issue(error)) }
            return value
        }
        func text(_ value: cs_osdi_value) throws(OSDIError) -> String {
            try OSDINativeText.copy(value.string_value, maximumBytes: maximumStringBytes)
        }
        if info.arrayLength == 0 {
            let value = try element(0)
            switch info.type {
            case .real: return .real(value.real_value)
            case .integer: return .integer(value.integer_value)
            case .string: return .string(try text(value))
            }
        }
        switch info.type {
        case .real:
            var values: [Double] = []; values.reserveCapacity(info.arrayLength)
            for index in 0..<info.arrayLength { values.append(try element(index).real_value) }
            return .realArray(values)
        case .integer:
            var values: [Int32] = []; values.reserveCapacity(info.arrayLength)
            for index in 0..<info.arrayLength { values.append(try element(index).integer_value) }
            return .integerArray(values)
        case .string:
            var values: [String] = []; values.reserveCapacity(info.arrayLength)
            for index in 0..<info.arrayLength { values.append(try text(element(index))) }
            return .stringArray(values)
        }
    }
}
