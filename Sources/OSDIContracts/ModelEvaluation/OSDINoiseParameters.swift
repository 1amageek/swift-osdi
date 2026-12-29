/// The frequency law of a white or flicker source: `power / pow(frequency, exponent)`.
public struct OSDINoiseParameters: Sendable, Equatable {
    /// The magnitude of the density at 1 Hz.
    public let power: Double
    /// The exponent of the frequency. It is zero for white noise.
    public let exponent: Double

    /// Creates the parameters of one source.
    public init(power: Double, exponent: Double) {
        self.power = power
        self.exponent = exponent
    }
}
