/// A physical quantity that the library describes, such as voltage or charge.
public struct OSDINature: Sendable, Equatable {
    public let name: String
    /// The nature or discipline from which this nature is derived. Its kind is 0 if there is none.
    public let parent: OSDINatureReference
    /// The index of the nature of the time derivative.
    public let derivativeNatureIndex: Int?
    /// The index of the nature of the time integral.
    public let integralNatureIndex: Int?
    /// The attributes that the library lists for this nature, in its order.
    ///
    /// If a name occurs twice, the first entry belongs to this nature. OpenVAF-Reloaded
    /// `fdf2522` declares one attribute too many, which is the first one of the next entry.
    public let attributes: [OSDIAttribute]

    /// Creates the description of a nature.
    public init(name: String, parent: OSDINatureReference, derivativeNatureIndex: Int?,
                integralNatureIndex: Int?, attributes: [OSDIAttribute]) throws(OSDIContractError) {
        guard !name.isEmpty, derivativeNatureIndex.map({ $0 >= 0 }) ?? true,
              integralNatureIndex.map({ $0 >= 0 }) ?? true else { throw .invalidDescriptor }
        self.name = name; self.parent = parent
        self.derivativeNatureIndex = derivativeNatureIndex; self.integralNatureIndex = integralNatureIndex
        self.attributes = attributes
    }
}
