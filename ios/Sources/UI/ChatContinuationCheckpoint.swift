/// Match persisted or live receipts to the DSH turn that owns the target message.
/// A page that lacks a proven turn boundary supplies no claimed checkpoints.
enum ChatContinuationCheckpoint {
    static func toolIDs(for checkpointTurn: Int?, in activities: [DSHToolActivity]) -> Set<String> {
        guard let checkpointTurn else { return [] }
        return Set(activities.filter { $0.checkpointTurn == checkpointTurn }.map(\.id))
    }
}
