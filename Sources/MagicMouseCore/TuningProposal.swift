import Foundation

/// A model can select only the index of a prevalidated, one-step change.
package enum TuningProposal: Sendable {
    case tap(TapEvidence.Candidate, nearby: Int)
    case edge(GripAnalysis.Change)

    package var summary: String {
        switch self {
        case .tap(let change, _): change.summary
        case .edge(let change): change.reason
        }
    }

    package var nearbyCount: Int {
        switch self {
        case .tap(_, let count): count
        case .edge(let change): change.nearbyCount
        }
    }

    package var count: Int {
        switch self {
        case .tap(let change, _): change.count
        case .edge(let change): change.count
        }
    }

    package func applying(to profile: TapProfile) -> TapProfile {
        var draft = profile
        switch self {
        case .tap(let change, _):
            guard abs(change.next - profile[change.option]) == change.option.spec.step else { return profile }
            draft[change.option] = change.next
        case .edge(let change):
            guard abs(change.next - profile[change.edge]) == 1 else { return profile }
            draft[change.edge] = change.next
        }
        return draft
    }

    package static func selection(_ index: Int, from candidates: [Self]) -> Self? {
        guard index > 0, index <= candidates.count else { return nil }
        return candidates[index - 1]
    }
}
