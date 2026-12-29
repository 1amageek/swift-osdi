/// The declared signal domain of a discipline.
public enum OSDIDisciplineDomain: UInt32, Sendable, Equatable {
    case notGiven = 0
    case discrete = 1
    case continuous = 2
}
