import OSDIContracts
import OSDIRuntime

/// The facts that a library states for all of its models.
struct OSDILibraryReport: Codable {
        struct Attribute: Codable {
        let name: String
        let value: OSDIEvaluateRequest.Value
        init(_ attribute: OSDIAttribute) { name = attribute.name; value = .init(attribute.value) }
    }
    struct Nature: Codable {
        let name: String
        let parentKind: UInt32
        let parentIndex: UInt32
        let derivativeNatureIndex: Int?
        let integralNatureIndex: Int?
        let attributes: [Attribute]
        init(_ nature: OSDINature) {
            name = nature.name; parentKind = nature.parent.kind; parentIndex = nature.parent.index
            derivativeNatureIndex = nature.derivativeNatureIndex; integralNatureIndex = nature.integralNatureIndex
            attributes = nature.attributes.map(Attribute.init)
        }
    }
    struct Discipline: Codable {
        let name: String
        let flowNatureIndex: Int?
        let potentialNatureIndex: Int?
        let domain: UInt32
        let flowAttributes: [Attribute]
        let potentialAttributes: [Attribute]
        let userAttributes: [Attribute]
        init(_ discipline: OSDIDiscipline) {
            name = discipline.name; flowNatureIndex = discipline.flowNatureIndex
            potentialNatureIndex = discipline.potentialNatureIndex; domain = discipline.domain.rawValue
            flowAttributes = discipline.flowAttributes.map(Attribute.init)
            potentialAttributes = discipline.potentialAttributes.map(Attribute.init)
            userAttributes = discipline.userAttributes.map(Attribute.init)
        }
    }
    struct LimitFunction: Codable {
        let name: String
        let argumentCount: Int
    }

    let limitFunctions: [LimitFunction]
    let natures: [Nature]
    let disciplines: [Discipline]

    init(_ library: borrowing OSDILibrary) {
        limitFunctions = library.limitFunctions.map { LimitFunction(name: $0.name, argumentCount: $0.argumentCount) }
        natures = library.natures.map(Nature.init); disciplines = library.disciplines.map(Discipline.init)
    }
}
