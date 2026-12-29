/// One delayed waveform (`absdelay`) that the caller must supply.
///
/// The model gives no equation for the row of `outputNodeIndex`. The caller keeps the history
/// of `input` and adds the equation `output(t) = input(t - delay)` to that row.
public struct OSDIDelayInfo: Sendable, Equatable {
    /// The waveform to delay.
    public let input: OSDIModelInput
    /// The raw node whose unknown is the delayed value and whose row the caller owns.
    public let outputNodeIndex: Int
    /// `true` if the model also gives the largest delay that can occur.
    public let hasMaximumDelay: Bool

    /// Creates the description of one delay.
    public init(input: OSDIModelInput, outputNodeIndex: Int, hasMaximumDelay: Bool) throws(OSDIContractError) {
        guard outputNodeIndex >= 0 else { throw .invalidTopology }
        self.input = input
        self.outputNodeIndex = outputNodeIndex
        self.hasMaximumDelay = hasMaximumDelay
    }
}
