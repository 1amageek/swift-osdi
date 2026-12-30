import Foundation
import OSDIRuntime

/// Owned values exist only at the external JSON evidence boundary.
struct ConsumerSnapshot: Codable, Equatable {
    let f: [Double]
    let q: [Double]
    let conductances: [Double]
    let capacitances: [Double]
    let nextState: [Double]

    static func capture(_ view: borrowing OSDIEvaluationView) -> Self {
        Self(f: copy(view.f), q: copy(view.q), conductances: copy(view.conductances), capacitances: copy(view.capacitances),
             nextState: copy(view.nextState))
    }

    private static func copy(_ values: borrowing Span<Double>) -> [Double] {
        var result: [Double] = []
        result.reserveCapacity(values.count)
        for index in 0..<values.count { result.append(values[index]) }
        return result
    }
}
