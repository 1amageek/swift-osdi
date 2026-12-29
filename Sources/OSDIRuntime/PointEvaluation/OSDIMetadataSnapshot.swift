import COSDI
import OSDIContracts

internal struct OSDIMetadataSnapshot {
    let topology: OSDIPreparedTopology
    let jacobianEntries: [OSDIJacobianEntry]
    let noiseSources: [OSDINoiseSourceInfo]
    let parameters: [OSDIParameterInfo]
    let resolved: [OSDIResolvedParameter]
    let diagnostics: [OSDIDiagnostic]
    let setupOutcomes: OSDIEvaluationOutcomes

    init(library: OpaquePointer, evaluator: OpaquePointer, descriptor: OSDIDescriptorInfo,
         catalog: OSDIParameterCatalog, limits: OSDIEvaluationLimits) throws(OSDIError) {
        var info = cs_osdi_evaluator_info_record(), error = cs_osdi_error()
        guard cs_osdi_evaluator_info(evaluator, &info, &error) == 0 else { throw .native(NativeIssueBridge.issue(error)) }
        guard Int(info.node_count) == descriptor.nodeCount, Int(info.state_count) == descriptor.stateCount,
              info.active_unknown_count <= info.node_count, info.node_count == 0 || info.collapse_map != nil,
              info.diagnostic_count <= limits.maximumDiagnosticCount,
              info.diagnostic_count == 0 || info.diagnostics != nil,
              Int(info.jacobian_count) <= descriptor.jacobianEntryCount,
              info.jacobian_count == 0 || info.jacobian != nil else { throw .invalidRange }
        var nodes: [OSDINodeInfo] = []; nodes.reserveCapacity(descriptor.nodeCount)
        for index in 0..<descriptor.nodeCount {
            var node = cs_osdi_node_info_record()
            guard cs_osdi_node_info(library, UInt32(descriptor.index), UInt32(index), &node, &error) == 0 else {
                throw .native(NativeIssueBridge.issue(error))
            }
            guard node.has_reactive_residual <= 1 else { throw .invalidRange }
            let active = info.collapse_map![index]
            do {
                nodes.append(try OSDINodeInfo(index: index,
                    name: OSDINativeText.copy(node.name, maximumBytes: limits.maximumStringBytes),
                    units: OSDINativeText.copy(node.units, maximumBytes: limits.maximumStringBytes),
                    residualUnits: OSDINativeText.copy(node.residual_units, maximumBytes: limits.maximumStringBytes),
                    isFlow: node.is_flow != 0,
                    unknownNature: OSDINatureReference(kind: node.unknown_nature_kind, index: node.unknown_nature_index),
                    residualNature: OSDINatureReference(kind: node.residual_nature_kind, index: node.residual_nature_index),
                    activeUnknownIndex: active == UInt32.max ? nil : Int(active),
                    hasReactiveResidual: node.has_reactive_residual != 0))
            } catch let failure as OSDIError { throw failure }
            catch let failure as OSDIContractError { throw .contract(failure) }
            catch { throw .host(operation: "copy node metadata", underlying: error) }
        }
        setupOutcomes = OSDIEvaluationOutcomes(rawValue: info.model_flags)
        func input(_ pair: cs_osdi_node_pair) throws(OSDIContractError) -> OSDIModelInput {
            try OSDIModelInput(positiveNodeIndex: Int(pair.positive),
                negativeNodeIndex: pair.negative == UInt32.max ? nil : Int(pair.negative))
        }
        var inputs: [OSDIModelInput] = []; inputs.reserveCapacity(descriptor.inputCount)
        for index in 0..<descriptor.inputCount {
            var pair = cs_osdi_node_pair()
            guard cs_osdi_input_info(library, UInt32(descriptor.index), UInt32(index), &pair, &error) == 0 else {
                throw .native(NativeIssueBridge.issue(error))
            }
            do { inputs.append(try input(pair)) } catch { throw .contract(error) }
        }
        var delays: [OSDIDelayInfo] = []; delays.reserveCapacity(descriptor.delayCount)
        for index in 0..<descriptor.delayCount {
            var delay = cs_osdi_delay_info()
            guard cs_osdi_delay_info_at(library, UInt32(descriptor.index), UInt32(index), &delay, &error) == 0 else {
                throw .native(NativeIssueBridge.issue(error))
            }
            do {
                delays.append(try OSDIDelayInfo(input: input(delay.input), outputNodeIndex: Int(delay.output_node),
                    hasMaximumDelay: delay.has_maximum != 0))
            } catch { throw .contract(error) }
        }
        do { topology = try OSDIPreparedTopology(nodes: nodes, activeUnknownCount: Int(info.active_unknown_count),
            stateCount: Int(info.state_count), inputs: inputs, delays: delays) }
        catch { throw .contract(error) }
        var entries: [OSDIJacobianEntry] = []; entries.reserveCapacity(Int(info.jacobian_count))
        for index in 0..<Int(info.jacobian_count) {
            let position = info.jacobian![index]
            guard position.equation_node < info.node_count, position.unknown_node < info.node_count else { throw .invalidRange }
            do {
                entries.append(try OSDIJacobianEntry(equationNodeIndex: Int(position.equation_node),
                    unknownNodeIndex: Int(position.unknown_node),
                    structure: OSDIJacobianStructure(rawValue: position.structure)))
            } catch { throw .contract(error) }
        }
        jacobianEntries = entries
        let (noiseBytes, noiseOverflow) = UInt64(descriptor.noiseSourceCount).multipliedReportingOverflow(by: UInt64(MemoryLayout<OSDINoiseSourceInfo>.stride))
        guard !noiseOverflow, noiseBytes <= limits.maximumWorkspaceBytes else { throw .resourceLimit }
        var sources: [OSDINoiseSourceInfo] = []; sources.reserveCapacity(descriptor.noiseSourceCount)
        for index in 0..<descriptor.noiseSourceCount {
            var source = cs_osdi_noise_source_info_record()
            guard cs_osdi_noise_source_info(library, UInt32(descriptor.index), UInt32(index), &source, &error) == 0 else {
                throw .native(NativeIssueBridge.issue(error))
            }
            guard let kind = OSDINoiseSourceKind(rawValue: source.kind), source.positive_node < info.node_count,
                  source.negative_node == UInt32.max || source.negative_node < info.node_count else { throw .invalidRange }
            do {
                sources.append(try OSDINoiseSourceInfo(index: index,
                    name: OSDINativeText.copy(source.name, maximumBytes: limits.maximumStringBytes), kind: kind,
                    positiveNodeIndex: Int(source.positive_node),
                    negativeNodeIndex: source.negative_node == UInt32.max ? nil : Int(source.negative_node)))
            } catch let failure as OSDIError { throw failure }
            catch let failure as OSDIContractError { throw .contract(failure) }
            catch { throw .host(operation: "copy noise metadata", underlying: error) }
        }
        noiseSources = sources
        let (parameterCount, overflow) = descriptor.parameterCount.addingReportingOverflow(descriptor.operatingPointCount)
        guard !overflow else { throw .resourceLimit }
        guard catalog.parameters.count == parameterCount else { throw .invalidRange }
        var values: [OSDIResolvedParameter] = []
        for (index, fact) in catalog.parameters.enumerated() {
            if index < descriptor.parameterCount, fact.kind != .operatingPoint {
                let scopes: [OSDIParameterScope] = fact.kind == .instance ? [.model, .instance] : [.model]
                for scope in scopes {
                    var modelGiven: UInt32 = 0, instanceGiven: UInt32 = 0
                    let resolvedValue = try OSDINativeValue.copy(fact, maximumStringBytes: limits.maximumStringBytes) { element, value, error in
                        cs_osdi_evaluator_parameter(evaluator, UInt32(index), UInt32(scope.rawValue), element, &value,
                            &modelGiven, &instanceGiven, &error)
                    }
                    do {
                        values.append(try OSDIResolvedParameter(parameter: fact, scope: scope, value: resolvedValue,
                            isGiven: scope == .model ? modelGiven != 0 : instanceGiven != 0))
                    } catch { throw .contract(error) }
                }
            }
        }
        parameters = catalog.parameters; resolved = values
        var copiedDiagnostics: [OSDIDiagnostic] = []; copiedDiagnostics.reserveCapacity(Int(info.diagnostic_count))
        for index in 0..<Int(info.diagnostic_count) {
            let diagnostic = info.diagnostics![index]
            copiedDiagnostics.append(OSDIDiagnostic(level: diagnostic.level,
                message: try OSDINativeText.copy(diagnostic.message, maximumBytes: limits.maximumDiagnosticBytes)))
        }
        diagnostics = copiedDiagnostics
    }
}
