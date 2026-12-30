import COSDI
import OSDIContracts

/// Reads the effective values of one evaluation session in descriptor and scope order.
extension OSDIParameterCatalog {
    /// Returns a complete owned snapshot or throws before publishing any result.
    func resolve(evaluator: OpaquePointer, maximumStringBytes: UInt64) throws(OSDIError) -> [OSDIResolvedParameter] {
        var values: [OSDIResolvedParameter] = []
        values.reserveCapacity(resolvedCount)
        for read in reads {
            switch read {
            case .numeric(let range):
                try appendNumeric(range, evaluator: evaluator, to: &values)
            case .individual(let index):
                let fact = parameters[index]
                try appendIndividual(fact, scope: .model, evaluator: evaluator, limit: maximumStringBytes, to: &values)
                if fact.kind == .instance {
                    try appendIndividual(fact, scope: .instance, evaluator: evaluator, limit: maximumStringBytes, to: &values)
                }
            }
        }
        guard values.count == resolvedCount else { throw .invalidRange }
        return values
    }

    /// Transfers at most 2 KiB at a time, with no pointer retained by either side.
    private func appendNumeric(_ range: Range<Int>, evaluator: OpaquePointer,
                               to values: inout [OSDIResolvedParameter]) throws(OSDIError) {
        // InlineArray owns initialized, ABI-aligned pairs. C borrows an exclusive span
        // for one call, writes only the requested prefix and returns no native address.
        var rows = InlineArray<64, cs_osdi_numeric_pair>(repeating: .init())
        var error = cs_osdi_error()
        var first = range.lowerBound
        while first < range.upperBound {
            let count = min(rows.count, range.upperBound - first)
            var destination = rows.mutableSpan
            let status = destination.withUnsafeMutableBufferPointer { buffer in
                cs_osdi_evaluator_numeric_parameters(evaluator, UInt32(first), UInt32(count), buffer.baseAddress, &error)
            }
            // Preserve the scalar constructor's contract error at the first invalid value.
            if status == CS_OSDI_NONFINITE_OUTPUT { throw .contract(.invalidParameterValue) }
            guard status == 0 else { throw .native(NativeIssueBridge.issue(error)) }
            for offset in 0..<count {
                let fact = parameters[first + offset]
                let pair = rows[offset]
                try appendScalar(pair.model, fact: fact, scope: .model, to: &values)
                if fact.kind == .instance {
                    try appendScalar(pair.instance, fact: fact, scope: .instance, to: &values)
                }
            }
            first += count
        }
    }

    /// Uses the same validated public representation for both kinds of numeric scalar.
    private func appendScalar(_ scalar: cs_osdi_numeric_scalar, fact: borrowing OSDIParameterInfo,
                              scope: OSDIParameterScope, to values: inout [OSDIResolvedParameter]) throws(OSDIError) {
        let value: OSDIParameterValue = fact.type == .real ? .real(scalar.real_value) : .integer(scalar.integer_value)
        do {
            let resolved = try OSDIResolvedParameter(parameter: copy fact, scope: scope, value: value, isGiven: scalar.given != 0)
            values.append(resolved)
        } catch { throw .contract(error) }
    }

    /// Copies strings before another native access and checks every element of arrays.
    private func appendIndividual(_ fact: OSDIParameterInfo, scope: OSDIParameterScope,
                                  evaluator: OpaquePointer, limit: UInt64,
                                  to values: inout [OSDIResolvedParameter]) throws(OSDIError) {
        var modelGiven: UInt32 = 0, instanceGiven: UInt32 = 0
        let value = try OSDINativeValue.copy(fact, maximumStringBytes: limit) { element, value, error in
            cs_osdi_evaluator_parameter(evaluator, UInt32(fact.index), UInt32(scope.rawValue), element, &value,
                                        &modelGiven, &instanceGiven, &error)
        }
        let given = scope == .model ? modelGiven : instanceGiven
        do {
            let resolved = try OSDIResolvedParameter(parameter: fact, scope: scope, value: value, isGiven: given != 0)
            values.append(resolved)
        } catch { throw .contract(error) }
    }
}
