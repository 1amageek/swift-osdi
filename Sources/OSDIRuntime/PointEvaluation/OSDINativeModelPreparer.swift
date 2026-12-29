import COSDI
import OSDIContracts

/// Prepares the selected generated model once, preserving its parameter and topology semantics.
public struct OSDINativeModelPreparer: OSDIModelPreparing {
    public init() {}

    public func prepare(library: borrowing OSDILibrary, descriptorIndex: Int,
                        options: borrowing OSDIPreparationOptions) throws(OSDIError) -> OSDIPreparedModel {
        guard library.descriptors.indices.contains(descriptorIndex) else { throw .invalidRange }
        let descriptor = library.descriptors[descriptorIndex]
        let lease = try library.owner.acquireLease(descriptor: descriptor)
        let bridge = try OSDIPreparationBridge(options: options)
        var evaluator: OpaquePointer?
        var error = cs_osdi_error()
        let status = try lease.withNativeLibrary { handle in
            bridge.withOptions { nativeOptions in
                cs_osdi_prepare(handle, UInt32(descriptorIndex), nativeOptions, &evaluator, &error)
            }
        }
        guard status == 0 else {
            if let evaluator { cs_osdi_evaluator_destroy(evaluator) }
            throw .native(NativeIssueBridge.issue(error))
        }
        guard let evaluator else { throw .invalidRange }
        do {
            let snapshot = try lease.withParameterCatalog(maximumStringBytes: options.limits.maximumStringBytes) { handle, catalog throws(OSDIError) in
                try OSDIMetadataSnapshot(library: handle, evaluator: evaluator, descriptor: descriptor,
                    catalog: catalog, limits: options.limits)
            }
            return OSDIPreparedModel(handle: evaluator, lease: consume lease, topology: snapshot.topology,
                jacobianEntries: snapshot.jacobianEntries, noiseSources: snapshot.noiseSources,
                parameterMetadata: snapshot.parameters, resolvedParameters: snapshot.resolved, setupOutcomes: snapshot.setupOutcomes,
                diagnostics: snapshot.diagnostics, limits: options.limits, preparation: copy options, modelReference: library.reference)
        } catch {
            cs_osdi_evaluator_destroy(evaluator)
            throw error
        }
    }
}
