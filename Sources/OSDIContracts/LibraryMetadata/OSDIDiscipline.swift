/// A pair of flow and potential natures, such as `electrical`.
public struct OSDIDiscipline: Sendable, Equatable {
    public let name: String
    /// The index of the flow nature.
    public let flowNatureIndex: Int?
    /// The index of the potential nature.
    public let potentialNatureIndex: Int?
    public let domain: OSDIDisciplineDomain
    /// Attributes that this discipline overrides in its flow nature.
    public let flowAttributes: [OSDIAttribute]
    /// Attributes that this discipline overrides in its potential nature.
    public let potentialAttributes: [OSDIAttribute]
    /// Attributes of the discipline itself.
    public let userAttributes: [OSDIAttribute]

    /// Creates the description of a discipline.
    public init(name: String, flowNatureIndex: Int?, potentialNatureIndex: Int?, domain: OSDIDisciplineDomain,
                flowAttributes: [OSDIAttribute], potentialAttributes: [OSDIAttribute],
                userAttributes: [OSDIAttribute]) throws(OSDIContractError) {
        guard !name.isEmpty, flowNatureIndex.map({ $0 >= 0 }) ?? true,
              potentialNatureIndex.map({ $0 >= 0 }) ?? true else { throw .invalidDescriptor }
        self.name = name; self.flowNatureIndex = flowNatureIndex; self.potentialNatureIndex = potentialNatureIndex
        self.domain = domain; self.flowAttributes = flowAttributes
        self.potentialAttributes = potentialAttributes; self.userAttributes = userAttributes
    }
}
