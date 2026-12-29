import COSDI
import OSDIContracts

/// Keeps image authority alive until all dependent native storage is destroyed.
@usableFromInline
internal struct OSDIStorageLease: ~Copyable, Sendable {
    let descriptor: OSDIDescriptorInfo
    private let owner: OSDILibraryOwner

    internal init(descriptor: OSDIDescriptorInfo, owner: OSDILibraryOwner) {
        self.descriptor = descriptor
        self.owner = owner
    }

    internal func withNativeLibrary<Result>(_ body: (OpaquePointer) throws(OSDIError) -> Result) throws(OSDIError) -> Result {
        let handle = try owner.leasedHandle()
        return try body(handle)
    }

    /// Runs `body` with the native library and the parameter metadata of the leased descriptor.
    internal func withParameterCatalog<Result>(maximumStringBytes: UInt64,
        _ body: (OpaquePointer, OSDIParameterCatalog) throws(OSDIError) -> Result) throws(OSDIError) -> Result {
        let handle = try owner.leasedHandle()
        let catalog = try owner.parameterCatalog(descriptor: descriptor, handle: handle, maximumStringBytes: maximumStringBytes)
        return try body(handle, catalog)
    }

    deinit { owner.releaseLease() }
}
