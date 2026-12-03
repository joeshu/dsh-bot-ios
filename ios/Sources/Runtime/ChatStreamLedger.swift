import Foundation

/// Wire ordering is by batch ordinal, not time or byte count. A proven durable
/// checkpoint can heal a gap; unverified incremental text cannot.
struct ChatStreamLedger {
    enum DeltaDecision: Equatable { case apply, duplicate, hold }
    private(set) var highestSeen = 0
    private(set) var missingIncrement = false
    private(set) var needsHistoryRepair = false
    private var versioned = false

    mutating func receive(version: Int?, index: Int?) -> DeltaDecision {
        if version == nil, index == nil, !versioned { return missingIncrement ? .hold : .apply }
        guard version == 1, let index, index > 0, index < Int.max else {
            versioned = true
            missingIncrement = true
            needsHistoryRepair = true
            return .hold
        }
        versioned = true
        if index <= highestSeen { return .duplicate }
        if index != highestSeen + 1 {
            missingIncrement = true
            needsHistoryRepair = true
        }
        highestSeen = index
        return missingIncrement ? .hold : .apply
    }

    mutating func canCommit(version: Int?, through: Int?) -> Bool {
        if version == nil, through == nil, !versioned { return !missingIncrement }
        guard version == 1, let through, through >= highestSeen, through < Int.max else {
            needsHistoryRepair = true
            return false
        }
        versioned = true
        if through != highestSeen { needsHistoryRepair = true }
        highestSeen = through
        missingIncrement = false
        return true
    }

    func shouldReconcile(version: Int?, through: Int?) -> Bool {
        if version == nil, !versioned { return needsHistoryRepair }
        return needsHistoryRepair || version != 1 || through != highestSeen
    }
}

/// Records the received offsets of presented steps. The recovery boundary only
/// advances after SQLite has independently confirmed the corresponding sequence.
struct ChatDurabilityCursor {
    private struct Boundary {
        let sequence: Int
        let content: Int
        let reasoning: Int
    }
    private var awaiting: [Boundary] = []
    private(set) var content = 0
    private(set) var reasoning = 0
    private(set) var sequence: Int?

    mutating func record(sequence: Int, content: Int, reasoning: Int) {
        awaiting.append(.init(sequence: sequence, content: content, reasoning: reasoning))
        if awaiting.count > 128 { awaiting.removeFirst(awaiting.count - 128) }
    }

    @discardableResult
    mutating func acknowledge(through sequence: Int) -> Bool {
        guard let slot = awaiting.lastIndex(where: { $0.sequence <= sequence }) else { return false }
        let boundary = awaiting[slot]
        content = boundary.content
        reasoning = boundary.reasoning
        self.sequence = boundary.sequence
        awaiting.removeFirst(slot + 1)
        return true
    }
}

/// Bounded byte-tail storage for checkpoint work. Snapshotting never walks the
/// already committed transcript and never splits a UTF-8 code unit sequence.
struct ChatRecoveryTail {
    private let capacity: Int
    private var parts: [Data] = []
    private var head = 0
    private var buffered = 0

    init(capacity: Int) { self.capacity = max(4, capacity) }

    mutating func append(_ text: String) {
        guard !text.isEmpty else { return }
        let bytes = Data(text.utf8.suffix(capacity))
        if head < parts.count, parts[parts.count - 1].count + bytes.count <= 4 * 1024 {
            parts[parts.count - 1].append(bytes)
        } else {
            parts.append(bytes)
        }
        buffered += bytes.count
        while head < parts.count, buffered - parts[head].count >= capacity {
            buffered -= parts[head].count
            parts[head] = Data()
            head += 1
        }
        if head >= 32 {
            parts.removeFirst(head)
            head = 0
        }
    }

    func snapshot(maxBytes: Int) -> String {
        let count = min(min(buffered, capacity), max(0, maxBytes))
        guard count > 0 else { return "" }
        var remaining = count
        var suffixes: [Data] = []
        for piece in parts[head...].reversed() where remaining > 0 {
            let suffix = piece.suffix(remaining)
            suffixes.append(Data(suffix))
            remaining -= suffix.count
        }
        var bytes = Data()
        bytes.reserveCapacity(count)
        for part in suffixes.reversed() { bytes.append(part) }
        let start = bytes.firstIndex(where: { $0 & 0xC0 != 0x80 }) ?? bytes.endIndex
        return String(decoding: bytes[start...], as: UTF8.self)
    }
}
