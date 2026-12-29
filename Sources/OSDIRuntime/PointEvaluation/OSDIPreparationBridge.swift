import COSDI
import OSDIContracts

/// Cold lexical C tables; every string pointer is derived inside the single buffer borrow.
internal struct OSDIPreparationBridge {
    private struct Location {
        let nameOffset: Int
        let nameLength: Int
        let stringOffsets: [Int]
        /// The position of the first assigned element in the value table.
        let valueIndex: Int
    }
    private let options: OSDIPreparationOptions
    private let bytes: [CChar]
    private let parameters: [Location]
    private let simulation: [Location]
    private let connectedTerminals: UInt32

    init(options: borrowing OSDIPreparationOptions) throws(OSDIError) {
        guard let connected = UInt32(exactly: options.connectedTerminalCount) else { throw .invalidRange }
        let limits = options.limits
        let (parameterBytes, overflow1) = UInt64(options.parameters.count).multipliedReportingOverflow(by: UInt64(MemoryLayout<cs_osdi_parameter_assignment>.stride))
        let (simulationBytes, overflow2) = UInt64(options.simulationParameters.count).multipliedReportingOverflow(by: UInt64(MemoryLayout<cs_osdi_simulation_parameter>.stride))
        var elementCount: UInt64 = 0
        for assignment in options.parameters { elementCount += UInt64(max(assignment.value.arrayLength, 1)) }
        let (valueBytes, overflow4) = elementCount.multipliedReportingOverflow(by: UInt64(MemoryLayout<cs_osdi_value>.stride))
        let (assignmentBytes, overflow5) = parameterBytes.addingReportingOverflow(valueBytes)
        let (tableBytes, overflow3) = assignmentBytes.addingReportingOverflow(simulationBytes)
        guard !overflow1, !overflow2, !overflow3, !overflow4, !overflow5, tableBytes <= limits.maximumWorkspaceBytes else { throw .resourceLimit }
        var size: UInt64 = 0
        func count(_ text: String) throws(OSDIError) {
            let (width, overflow) = UInt64(text.utf8.count).addingReportingOverflow(1)
            let (next, totalOverflow) = size.addingReportingOverflow(width)
            guard !overflow, !totalOverflow, next <= limits.maximumStringBytes,
                  next <= UInt64(Int.max), next <= limits.maximumWorkspaceBytes - tableBytes else { throw .resourceLimit }
            size = next
        }
        for assignment in options.parameters {
            try count(assignment.name)
            for text in Self.texts(assignment.value) { try count(text) }
        }
        for parameter in options.simulationParameters {
            try count(parameter.name)
            if case .string(let value) = parameter.value { try count(value) }
        }
        var buffer: [CChar] = []; buffer.reserveCapacity(Int(size))
        func append(_ text: String) -> Int {
            let offset = buffer.count
            for byte in text.utf8 { buffer.append(CChar(bitPattern: byte)) }
            buffer.append(0)
            return offset
        }
        var valueIndex = 0
        var parameterLocations: [Location] = []; parameterLocations.reserveCapacity(options.parameters.count)
        for assignment in options.parameters {
            let offset = append(assignment.name)
            let stringOffsets = Self.texts(assignment.value).map(append)
            parameterLocations.append(Location(nameOffset: offset, nameLength: assignment.name.utf8.count,
                stringOffsets: stringOffsets, valueIndex: valueIndex))
            valueIndex += max(assignment.value.arrayLength, 1)
        }
        var simulationLocations: [Location] = []; simulationLocations.reserveCapacity(options.simulationParameters.count)
        for parameter in options.simulationParameters {
            let offset = append(parameter.name)
            let stringOffsets = Self.texts(parameter.value).map(append)
            simulationLocations.append(Location(nameOffset: offset, nameLength: parameter.name.utf8.count,
                stringOffsets: stringOffsets, valueIndex: 0))
        }
        self.options = copy options; bytes = buffer
        parameters = parameterLocations; simulation = simulationLocations; connectedTerminals = connected
    }

    func withOptions<Result>(_ body: (UnsafePointer<cs_osdi_prepare_options>) -> Result) -> Result {
        bytes.withUnsafeBufferPointer { strings in
            var values: [cs_osdi_value] = []
            for (index, location) in parameters.enumerated() {
                values.append(contentsOf: nativeValues(options.parameters[index].value, offsets: location.stringOffsets, strings: strings))
            }
            return values.withUnsafeBufferPointer { values in
            var assignments: [cs_osdi_parameter_assignment] = []; assignments.reserveCapacity(parameters.count)
            for (index, location) in parameters.enumerated() {
                var assignment = cs_osdi_parameter_assignment()
                assignment.name = cs_osdi_string_view(data: strings.baseAddress!.advanced(by: location.nameOffset), length: UInt64(location.nameLength))
                assignment.scope = UInt32(options.parameters[index].scope.rawValue)
                assignment.element_count = UInt32(options.parameters[index].value.arrayLength)
                assignment.values = values.baseAddress! + location.valueIndex
                assignments.append(assignment)
            }
            var simulationValues: [cs_osdi_simulation_parameter] = []; simulationValues.reserveCapacity(simulation.count)
            for (index, location) in simulation.enumerated() {
                var parameter = cs_osdi_simulation_parameter()
                parameter.name = cs_osdi_string_view(data: strings.baseAddress!.advanced(by: location.nameOffset), length: UInt64(location.nameLength))
                parameter.value = nativeValues(options.simulationParameters[index].value, offsets: location.stringOffsets, strings: strings)[0]
                simulationValues.append(parameter)
            }
            return assignments.withUnsafeBufferPointer { assignmentBuffer in
                simulationValues.withUnsafeBufferPointer { simulationBuffer in
                    var native = cs_osdi_prepare_options()
                    native.temperature_kelvin = options.temperatureKelvin
                    native.connected_terminal_count = connectedTerminals
                    native.parameters = assignmentBuffer.baseAddress; native.parameter_count = UInt64(assignments.count)
                    native.simulation_parameters = simulationBuffer.baseAddress; native.simulation_parameter_count = UInt64(simulationValues.count)
                    native.supplies_delay_history = options.suppliesDelayHistory ? 1 : 0
                    native.limits = cs_osdi_evaluation_limits(maximum_workspace_bytes: options.limits.maximumWorkspaceBytes,
                        maximum_diagnostic_count: options.limits.maximumDiagnosticCount,
                        maximum_diagnostic_bytes: options.limits.maximumDiagnosticBytes,
                        maximum_string_bytes: options.limits.maximumStringBytes)
                    return withUnsafePointer(to: &native, body)
                }
            }
            }
        }
    }

    /// Returns the strings of a value in element order.
    private static func texts(_ value: OSDIParameterValue) -> [String] {
        switch value {
        case .string(let text): [text]
        case .stringArray(let texts): texts
        case .real, .integer, .realArray, .integerArray: []
        }
    }

    /// Returns one native value for a scalar, or one for each array element.
    private func nativeValues(_ value: OSDIParameterValue, offsets: [Int], strings: UnsafeBufferPointer<CChar>) -> [cs_osdi_value] {
        func native(_ set: (inout cs_osdi_value) -> Void) -> cs_osdi_value {
            var result = cs_osdi_value(); result.value_type = UInt32(value.type.rawValue); set(&result)
            return result
        }
        switch value {
        case .real(let number): return [native { $0.real_value = number }]
        case .integer(let number): return [native { $0.integer_value = number }]
        case .realArray(let numbers): return numbers.map { number in native { $0.real_value = number } }
        case .integerArray(let numbers): return numbers.map { number in native { $0.integer_value = number } }
        case .string, .stringArray:
            return zip(Self.texts(value), offsets).map { text, offset in
                native { $0.string_value = cs_osdi_string_view(data: strings.baseAddress! + offset, length: UInt64(text.utf8.count)) }
            }
        }
    }
}
