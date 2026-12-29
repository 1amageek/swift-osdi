import OSDIContracts
import OSDIRuntime

/// The additional facts of a schema 3 report.
enum OSDICompleteReport {
    typealias Value = OSDIEvaluateRequest.Value

    struct Attribute: Codable {
        let name: String
        let value: Value
        init(_ attribute: OSDIAttribute) { name = attribute.name; value = Value(attribute.value) }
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
    struct Library: Codable {
        let limitFunctions: [LimitFunction]
        let natures: [Nature]
        let disciplines: [Discipline]
        init(_ library: borrowing OSDILibrary) {
            limitFunctions = library.limitFunctions.map { LimitFunction(name: $0.name, argumentCount: $0.argumentCount) }
            natures = library.natures.map(Nature.init); disciplines = library.disciplines.map(Discipline.init)
        }
    }
    struct Input: Codable {
        let positiveNodeIndex: Int
        let negativeNodeIndex: Int?
        init(_ input: OSDIModelInput) { positiveNodeIndex = input.positiveNodeIndex; negativeNodeIndex = input.negativeNodeIndex }
    }
    struct Delay: Codable {
        let input: Input
        let outputNodeIndex: Int
        let hasMaximumDelay: Bool
    }
    struct Entry: Codable {
        let equationNodeIndex: Int
        let unknownNodeIndex: Int
        let structure: UInt32
    }
    struct Prepared: Codable {
        let inputs: [Input]
        let delays: [Delay]
        let jacobianEntries: [Entry]
        let setupOutcomes: [String]
        init(_ model: borrowing OSDIPreparedModel) {
            inputs = model.topology.inputs.map(Input.init)
            delays = model.topology.delays.map {
                Delay(input: Input($0.input), outputNodeIndex: $0.outputNodeIndex, hasMaximumDelay: $0.hasMaximumDelay)
            }
            jacobianEntries = model.jacobianEntries.map {
                Entry(equationNodeIndex: $0.equationNodeIndex, unknownNodeIndex: $0.unknownNodeIndex, structure: $0.structure.rawValue)
            }
            setupOutcomes = names(model.setupOutcomes)
        }
    }
    struct NamedValue: Codable {
        let name: String
        let value: Value
    }
    struct DelayValue: Codable {
        let delaySeconds: Double
        let maximumDelaySeconds: Double?
    }
    struct NoiseParameters: Codable {
        let index: Int
        let power: Double
        let exponent: Double
    }
    struct Evaluation: Codable {
        let outcomes: [String]
        let operatingPoint: [NamedValue]?
        let resistiveLimitingCorrections: [Double]
        let reactiveLimitingCorrections: [Double]
        let delays: [DelayValue]
        let noiseParameters: [NoiseParameters]
    }

    static func names(_ outcomes: OSDIEvaluationOutcomes) -> [String] {
        [(OSDIEvaluationOutcomes.limited, "limited"), (.finishRequested, "finishRequested"), (.stopRequested, "stopRequested")]
            .filter { outcomes.contains($0.0) }.map(\.1)
    }
}
