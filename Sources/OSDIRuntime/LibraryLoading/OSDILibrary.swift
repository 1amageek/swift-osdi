import CircuiteFoundation
import OSDIContracts

/// Shared library lifetime with immutable historical descriptor metadata.
public struct OSDILibrary: Sendable {
    public let descriptors: [OSDIDescriptorInfo]
    /// The functions that the models call through `$limit`.
    public let limitFunctions: [OSDILimitFunctionInfo]
    /// The physical quantities that the library describes.
    public let natures: [OSDINature]
    /// The disciplines that the library describes.
    public let disciplines: [OSDIDiscipline]
    public let reference: ArtifactReference
    public let descriptorStride: UInt64
    internal let owner: OSDILibraryOwner
    private let limits: OSDILoadLimits

    internal init(owner: OSDILibraryOwner, descriptors: [OSDIDescriptorInfo], descriptions: OSDILibraryDescriptions,
                  reference: ArtifactReference, descriptorStride: UInt64, limits: OSDILoadLimits) {
        self.owner = owner
        self.descriptors = descriptors
        limitFunctions = descriptions.limitFunctions
        natures = descriptions.natures
        disciplines = descriptions.disciplines
        self.reference = reference
        self.descriptorStride = descriptorStride
        self.limits = limits
    }

    /// Returns the nature that a node reference denotes, or `nil` if there is none.
    ///
    /// A discipline reference denotes the flow or the potential nature of that discipline.
    public func nature(for reference: OSDINatureReference) throws(OSDIError) -> OSDINature? {
        func entry<Element>(_ values: [Element], _ index: Int) throws(OSDIError) -> Element {
            guard values.indices.contains(index) else { throw .invalidRange }
            return values[index]
        }
        let index = Int(reference.index)
        let natureIndex: Int?
        switch reference.kind {
        case 0: natureIndex = nil
        case 1: natureIndex = index
        case 2: natureIndex = try entry(disciplines, index).flowNatureIndex
        case 3: natureIndex = try entry(disciplines, index).potentialNatureIndex
        default: throw .invalidRange
        }
        guard let natureIndex else { return nil }
        return try entry(natures, natureIndex)
    }

    /// Retains the image until this exclusive storage has freed all native bytes.
    package func makeStorage(descriptorIndex: Int) throws(OSDIError) -> OSDIStorage {
        guard descriptors.indices.contains(descriptorIndex) else { throw .invalidRange }
        let lease = try owner.acquireLease(descriptor: descriptors[descriptorIndex])
        return try OSDIStorage(lease: consume lease, maximumByteCount: limits.maximumStorageBytes)
    }

    /// Refuses active storage; an unsuccessful close can be retried on this value.
    public func close() throws(OSDIError) {
        do { try owner.close() }
        catch {
            switch error {
            case .native, .host:
                throw .cleanupRequired(cause: error, owner: OSDIPendingLibraryCleanup(owner: owner))
            default:
                throw error
            }
        }
    }
}
