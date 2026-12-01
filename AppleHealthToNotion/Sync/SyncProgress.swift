import Foundation

struct SyncProgress: Equatable, Sendable {
    enum Phase: String, Sendable {
        case preparing
        case reading
        case planning
        case writing
        case deleting
        case finishing
    }

    var phase: Phase
    var message: String
    var completed: Int = 0
    var total: Int = 0

    var fraction: Double? {
        guard total > 0 else { return nil }
        return min(1, max(0, Double(completed) / Double(total)))
    }
}
