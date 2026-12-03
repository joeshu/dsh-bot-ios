import Foundation

/// Shared timeline anchors win for known tools. Records absent from a provided
/// map remain available without borrowing a number that points to another row.
enum ChatTrajectoryProjection {
    struct Step: Identifiable {
        let number: Int?
        let activity: DSHToolActivity
        var id: String { activity.id }
    }

    static func steps(_ activities: [DSHToolActivity], numbers: [String: Int]) -> [Step] {
        let ordered = ChatTimelineOrdering.ordered(activities) {
            .init(id: $0.id, sequence: $0.callSequence ?? $0.sequence, timestamp: $0.timestamp)
        }
        guard !numbers.isEmpty else {
            return ordered.enumerated().map { Step(number: $0.offset + 1, activity: $0.element) }
        }
        // Preserve supplemental records' slots and call order when members
        // share a single numbered tool group on the chat timeline.
        let numbered = ordered.enumerated().compactMap { entry -> (rank: Int, offset: Int, activity: DSHToolActivity)? in
            guard let rank = numbers[entry.element.id] else { return nil }
            return (rank, entry.offset, entry.element)
        }.sorted { left, right in
            left.rank == right.rank ? left.offset < right.offset : left.rank < right.rank
        }
        var iterator = numbered.makeIterator()
        return ordered.map { activity in
            guard numbers[activity.id] != nil, let shared = iterator.next() else {
                return Step(number: nil, activity: activity)
            }
            return Step(number: shared.rank, activity: shared.activity)
        }
    }
}
