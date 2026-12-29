/// The delay of one waveform at the evaluated point.
public struct OSDIDelayValue: Sendable, Equatable {
    /// The delay in seconds.
    public let delaySeconds: Double
    /// The largest delay that can occur in seconds, if the model gives one.
    public let maximumDelaySeconds: Double?

    /// Creates a delay value.
    public init(delaySeconds: Double, maximumDelaySeconds: Double?) {
        self.delaySeconds = delaySeconds
        self.maximumDelaySeconds = maximumDelaySeconds
    }
}
