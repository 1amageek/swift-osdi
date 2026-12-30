import OSDIContracts

/// Preserves exceptional real array elements only in reported operating points.
enum OSDIOperatingPointReportValue: Codable {
    case ordinary(OSDIEvaluateRequest.Value)
    case realArray([Double])

    private enum Keys: String, CodingKey { case kind, reals }

    /// Retains the model's element order, including nonfinite observations.
    init(_ value: OSDIParameterValue) {
        if case .realArray(let values) = value { self = .realArray(values) }
        else { self = .ordinary(.init(value)) }
    }

    /// Writes finite elements as numbers and only exceptional elements as tokens.
    func encode(to encoder: any Encoder) throws {
        switch self {
        case .ordinary(let value):
            try value.encode(to: encoder)
        case .realArray(let values):
            var record = encoder.container(keyedBy: Keys.self)
            try record.encode("realArray", forKey: .kind)
            var elements = record.nestedUnkeyedContainer(forKey: .reals)
            for value in values {
                if value.isFinite { try elements.encode(value) }
                else { try elements.encode(value.isNaN ? "nan" : value > 0 ? "infinity" : "-infinity") }
            }
        }
    }

    /// Checks the report during readback without extending the request grammar.
    init(from decoder: any Decoder) throws {
        let record = try decoder.container(keyedBy: Keys.self)
        guard try record.decode(String.self, forKey: .kind) == "realArray" else {
            self = .ordinary(try OSDIEvaluateRequest.Value(from: decoder))
            return
        }
        var elements = try record.nestedUnkeyedContainer(forKey: .reals)
        var values: [Double] = []
        while !elements.isAtEnd {
            do {
                let number = try elements.decode(Double.self)
                values.append(number)
            } catch DecodingError.typeMismatch {
                switch try elements.decode(String.self) {
                case "nan": values.append(.nan)
                case "infinity": values.append(.infinity)
                case "-infinity": values.append(-.infinity)
                default: throw DecodingError.dataCorruptedError(in: elements, debugDescription: "Unknown observation")
                }
            }
        }
        self = .realArray(values)
    }
}
