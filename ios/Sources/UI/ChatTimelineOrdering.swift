import Foundation

/// Projects mixed persisted and temporary rows into a single chronological order.
enum ChatTimelineOrdering {
    struct Key {
        let id: String
        let sequence: Int?
        let timestamp: Date
    }

    static func ordered<Row>(_ rows: [Row], by key: (Row) -> Key) -> [Row] {
        // Build the key exactly once. Persisted rows retain their authoritative
        // event sequence even when timestamps go backwards after a clock change.
        var durable: [(Row, Key)] = []
        var loose: [(Row, Key)] = []
        for row in rows {
            let entry = (row, key(row))
            if entry.1.sequence != nil {
                durable.append(entry)
            } else {
                loose.append(entry)
            }
        }
        func chronology(_ a: (Row, Key), _ b: (Row, Key)) -> Bool {
            if a.1.timestamp != b.1.timestamp { return a.1.timestamp < b.1.timestamp }
            return a.1.id < b.1.id
        }
        durable.sort {
            let a = $0.1.sequence ?? 0
            let b = $1.1.sequence ?? 0
            return a == b ? chronology($0, $1) : a < b
        }
        loose.sort(by: chronology)
        var result: [Row] = []
        result.reserveCapacity(rows.count)
        var cursor = 0
        var comparableTime = Date.distantPast
        for (row, key) in durable {
            comparableTime = max(comparableTime, key.timestamp)
            // Use a monotone timestamp for the merge. An equal time keeps the
            // persisted row first; temporary rows use ID as a deterministic tie.
            while cursor < loose.count, loose[cursor].1.timestamp < comparableTime {
                result.append(loose[cursor].0)
                cursor += 1
            }
            result.append(row)
        }
        result.append(contentsOf: loose[cursor...].map { $0.0 })
        return result
    }
}

struct ChatWorklogGroup: Identifiable {
    let id: String
    let rows: [ChatTranscriptRow]
    let thinkingCount: Int
    let toolCount: Int
    let failedCount: Int
    let hasUnresolvedFailure: Bool
    let latestToolName: String?
    let totalDurationMs: Int
    let unresolvedFailedActivities: [DSHToolActivity]

    var activities: [DSHToolActivity] {
        rows.flatMap { row -> [DSHToolActivity] in
            switch row {
            case .tool(let activity): return [activity]
            case .toolBurst(let items): return items
            case .worklog(let nested): return nested.activities
            default: return []
            }
        }
    }

    static func unresolvedFailures(_ tools: [DSHToolActivity]) -> [DSHToolActivity] {
        struct Operation: Hashable { let name: String; let arguments: String }
        var successes: [Operation: Int] = [:]
        var unresolved: [DSHToolActivity] = []
        for tool in tools.reversed() {
            let key = Operation(name: tool.toolName, arguments: tool.arguments)
            if tool.phase == "completed", let seq = tool.callSequence {
                successes[key] = max(seq, successes[key] ?? Int.min)
            } else if tool.phase == "failed", !tool.wasBlockedByTextOnlyRetry {
                if let end = tool.sequence, let next = successes[key], next > end,
                   !tool.arguments.isEmpty, tool.arguments != "{}", !tool.arguments.hasSuffix("…"),
                   !tool.arguments.contains("REDACTED"), !tool.arguments.contains("***") { continue }
                unresolved.append(tool)
            }
        }
        return unresolved.reversed()
    }

    static func build(from rows: [ChatTranscriptRow]) -> Self {
        var thinking = 0
        var tools: [DSHToolActivity] = []
        for row in rows {
            switch row {
            case .message(let msg) where msg.role == "assistant" && !msg.reasoning.isEmpty:
                thinking += 1
            case .tool(let activity):
                tools.append(activity)
            case .toolBurst(let items):
                tools.append(contentsOf: items)
            default:
                break
            }
        }
        let unresolvedFailed = unresolvedFailures(tools)
        let unresolvedFailure = !unresolvedFailed.isEmpty
        let totalDurationMs = tools.compactMap(\.durationMs).filter { $0 > 0 }.reduce(0) { sum, val in
            sum + min(val, Int.max - sum)
        }
        let id = rows.first?.id ?? UUID().uuidString
        return Self(
            id: id,
            rows: rows,
            thinkingCount: thinking,
            toolCount: tools.count,
            failedCount: unresolvedFailed.count,
            hasUnresolvedFailure: unresolvedFailure,
            latestToolName: tools.last?.toolName,
            totalDurationMs: totalDurationMs,
            unresolvedFailedActivities: Array(unresolvedFailed.suffix(2))
        )
    }

    func replacingTools(with replacements: [String: DSHToolActivity]) -> Self {
        let updatedRows: [ChatTranscriptRow] = rows.map { row in
            switch row {
            case .tool(let activity):
                return .tool(replacements[activity.id] ?? activity)
            case .toolBurst(let activities):
                return .toolBurst(activities.map { replacements[$0.id] ?? $0 })
            default:
                return row
            }
        }
        return Self.build(from: updatedRows)
    }
}

enum ChatTranscriptRow: Identifiable {
    case message(ChatMessageItem)
    case tool(DSHToolActivity)
    case toolBurst([DSHToolActivity])
    case worklog(ChatWorklogGroup)
    case approval(DSHApprovalAudit)

    var id: String {
        switch self {
        case .message(let message): return "message-\(message.id)"
        case .tool(let activity): return "tool-\(activity.id)"
        case .toolBurst(let items): return "tool-\(items.first?.id ?? "empty")"
        case .worklog(let group): return "worklog-\(group.id)"
        case .approval(let audit): return "approval-\(audit.id)"
        }
    }

    var timestamp: Date {
        switch self {
        case .message(let message): return message.timestamp
        case .tool(let activity): return activity.timestamp
        case .toolBurst(let items): return items.first?.timestamp ?? .distantPast
        case .worklog(let group): return group.rows.first?.timestamp ?? .distantPast
        case .approval(let audit): return audit.timestamp
        }
    }

    var sequence: Int? {
        switch self {
        case .message(let message): return message.sequence
        case .tool(let activity): return activity.callSequence ?? activity.sequence
        case .toolBurst(let items): return items.first?.callSequence ?? items.first?.sequence
        case .worklog(let group): return group.rows.first?.sequence
        case .approval(let audit): return audit.sequence
        }
    }
}

/// Navigation uses the latest visible user turn, not a second timeline.
struct ChatTimelineStep: Identifiable, Equatable {
    let id: String
    let targetID: String
    let toolID: String?
    let number: Int

    static func latestTurn(in rows: [ChatTranscriptRow]) -> [Self] {
        guard let boundary = rows.lastIndex(where: {
            if case .message(let message) = $0 { return message.role == "user" }
            return false
        }) else { return [] }
        var steps: [Self] = []
        func appendSteps(for row: ChatTranscriptRow, containerTargetID: String? = nil) {
            switch row {
            case .message(let message) where message.role == "assistant":
                let target = containerTargetID ?? message.id
                if let parts = message.assistantSlices() {
                    for part in parts {
                        if part.kind == .text && DSChatControlText.assistantDisplay(part.value)
                            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                        steps.append(.init(id: part.id, targetID: target, toolID: nil, number: steps.count + 1))
                    }
                } else {
                    if !message.reasoning.isEmpty {
                        steps.append(.init(id: message.id + ":thinking", targetID: target,
                                           toolID: nil, number: steps.count + 1))
                    }
                    if message.historyPreview == true || message.incomplete == true || message.retried == true
                        || !DSChatControlText.assistantDisplay(message.content)
                            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        steps.append(.init(id: message.id, targetID: target, toolID: nil, number: steps.count + 1))
                    }
                }
            case .tool(let activity):
                steps.append(.init(id: row.id, targetID: containerTargetID ?? row.id, toolID: activity.id, number: steps.count + 1))
            case .toolBurst(let activities):
                for activity in activities {
                    steps.append(.init(id: "tool-\(activity.id)", targetID: containerTargetID ?? row.id, toolID: activity.id, number: steps.count + 1))
                }
            case .worklog(let group):
                for inner in group.rows {
                    appendSteps(for: inner, containerTargetID: row.id)
                }
            default: break
            }
        }
        for row in rows.dropFirst(boundary + 1) {
            appendSteps(for: row)
        }
        return steps
    }
}

/// First row that actually intersects the reader viewport. A preference reducer
/// retains one small value rather than building an array/dictionary on every scroll.
struct ChatReadingAnchor: Equatable {
    let id: String
    let top: CGFloat

    static func visible(_ id: String, frame: CGRect, height: CGFloat) -> Self? {
        guard height.isFinite, height > 0, frame.minY.isFinite, frame.maxY.isFinite,
              frame.maxY > 0, frame.minY < height, frame.height > 0 else { return nil }
        return .init(id: id, top: frame.minY)
    }

    static func first(_ lhs: Self?, _ rhs: Self?) -> Self? {
        guard let lhs else { return rhs }
        guard let rhs else { return lhs }
        if lhs.top != rhs.top { return lhs.top < rhs.top ? lhs : rhs }
        return lhs.id <= rhs.id ? lhs : rhs
    }
}

/// One scoped snapshot serves the transcript, active tools and trajectory tab.
/// Live receipts and mutations in another session cannot force settled sorting.
final class ChatTranscriptProjection {
    struct Input: Equatable {
        let sessionID: String
        let messages: [ChatMessageItem]
        let activities: [DSHToolActivity]
        let approvals: [DSHApprovalAudit]
        let activeTurnID: String?
        let showsApprovals: Bool
        var activeTurnAllID: String? = nil
        var cappedAfterSequence: Int? = nil
    }

    private static func toolReceiptsByUserMessage(rows: [ChatTranscriptRow], liveActivities: [DSHToolActivity]) -> [String: [DSHToolActivity]] {
        var groups: [String: [DSHToolActivity]] = [:]
        var userBoundaries: [(id: String, sequence: Int?, timestamp: Date)] = []
        var userID: String?
        var seen: Set<String> = []
        for row in rows {
            let receipts: [DSHToolActivity]
            switch row {
            case .message(let message) where message.role == "user":
                userID = message.id
                userBoundaries.append((message.id, message.sequence, message.timestamp))
                continue
            case .tool(let receipt): receipts = [receipt]
            case .toolBurst(let burst): receipts = burst
            case .worklog(let group): receipts = group.activities
            default: continue
            }
            if let userID {
                groups[userID, default: []].append(contentsOf: receipts.filter { seen.insert($0.id).inserted })
            }
        }

        let sequencedUsers = userBoundaries.compactMap { boundary -> (id: String, sequence: Int)? in
            guard let sequence = boundary.sequence else { return nil }
            return (boundary.id, sequence)
        }
        for activity in liveActivities where seen.insert(activity.id).inserted {
            let ownerID: String?
            if let temporaryTurn = userBoundaries.last(where: { $0.id == activity.turnId && $0.sequence == nil }) {
                ownerID = temporaryTurn.id
            } else if let sequence = activity.callSequence ?? activity.sequence, !sequencedUsers.isEmpty {
                // A tool that began before a steer stays with the original user turn.
                var low = 0
                var high = sequencedUsers.count
                while low < high {
                    let middle = low + (high - low) / 2
                    if sequencedUsers[middle].sequence <= sequence { low = middle + 1 }
                    else { high = middle }
                }
                ownerID = low > 0 ? sequencedUsers[low - 1].id : nil
            } else if let exactTurn = userBoundaries.last(where: { $0.id == activity.turnId }) {
                // Before the user message is committed, its temporary ID is the turn ID.
                ownerID = exactTurn.id
            } else {
                ownerID = userBoundaries.last(where: { $0.timestamp <= activity.timestamp })?.id
            }
            if let ownerID {
                groups[ownerID, default: []].append(activity)
            }
        }
        return groups
    }

    /// Built once per transcript revision. The dock can redraw with each token.
    struct ToolNavigation {
        let records: [DSHToolActivity]
        let positions: [String: Int]
        let failureCount: Int
        let needsReviewCount: Int
        let nextFailure: [Int?]
        let blocked: Set<Int>

        init(_ items: [DSHToolActivity]) {
            let ordered = ChatTimelineOrdering.ordered(items) {
                .init(id: $0.id, sequence: $0.callSequence, timestamp: $0.startedAt ?? $0.timestamp)
            }
            records = ordered
            var indices: [String: Int] = [:]
            var skipped: Set<Int> = []
            var failures = 0
            var unknown = 0
            let pending = ordered.contains { $0.phase == "failed" }
                ? Set(ChatWorklogGroup.unresolvedFailures(ordered).map(\.id)) : Set<String>()
            let prioritizePending = !pending.isEmpty || ordered.contains { $0.phase == "unknown" && !$0.wasBlockedByTextOnlyRetry }
            var next = [Int?](repeating: nil, count: ordered.count)
            var first: Int?
            for i in ordered.indices.reversed() {
                let item = ordered[i]
                indices["tool-" + item.id] = i
                next[i] = first
                if item.wasBlockedByTextOnlyRetry { skipped.insert(i) }
                else if item.phase == "unknown" { first = i; unknown += 1 }
                else if item.phase == "failed" {
                    if !prioritizePending || pending.contains(item.id) { first = i }
                    failures += 1
                }
            }
            if let first {
                for i in ordered.indices.reversed() {
                    if next[i] != nil { break }
                    next[i] = first
                }
            }
            positions = indices
            failureCount = failures
            needsReviewCount = unknown + pending.count
            nextFailure = next
            blocked = skipped
        }
    }

    struct Snapshot {
        let navigation: ToolNavigation
        let rows: [ChatTranscriptRow]
        let sessionActivities: [DSHToolActivity]
        let sessionAudits: [DSHApprovalAudit]
        let liveActivities: [DSHToolActivity]
        let toolReceiptsByUserMessage: [String: [DSHToolActivity]]
        let linkedAuditsByToolID: [String: [DSHApprovalAudit]]
        let approvalSummariesByToolID: [String: String]
        let maxActivitySequence: Int?
        let runningTurnIDs: Set<String>
        let dayDividerLabelsByRowID: [String: String]
        let turnCount: Int
        let steps: [ChatTimelineStep]
        let stepNumbers: [String: Int]
        let toolStepNumbers: [String: Int]
        let replyChrome: ReplyChrome
    }

    /// Repeated model steps are not separate replies. Display identity once and
    /// leave the normal message actions on the final visible answer of each turn.
    struct ReplyChrome {
        var headerIDs: Set<String> = []
        var headerOwner: [String: String] = [:]
        var latestUserID: String?
        var footerIDs: Set<String> = []
        var latestAssistantIDs: Set<String> = []
        var latestTurnHasAssistant: Bool { !latestAssistantIDs.isEmpty }

        init(rows: [ChatTranscriptRow]) {
            var lastAnswerID: String?
            var hasAssistant = false
            for row in rows {
                switch row {
                case .tool, .toolBurst:
                    lastAnswerID = nil
                case .worklog:
                    lastAnswerID = nil
                case .approval:
                    continue
                case .message(let item):
                    if item.role == "user" {
                        if let lastAnswerID { footerIDs.insert(lastAnswerID) }
                        lastAnswerID = nil
                        latestUserID = item.id
                        hasAssistant = false
                        latestAssistantIDs.removeAll(keepingCapacity: true)
                    } else if item.role == "assistant" {
                        latestAssistantIDs.insert(item.id)
                        if !hasAssistant {
                            headerIDs.insert(item.id)
                            headerOwner[item.id] = latestUserID
                            hasAssistant = true
                        }
                        if item.incomplete != true && item.historyPreview != true
                           && DSChatControlText.hasVisibleAssistantContent(item.content) {
                            lastAnswerID = item.id
                        } else {
                            lastAnswerID = nil
                        }
                    }
                }
            }
            if let lastAnswerID { footerIDs.insert(lastAnswerID) }
        }
    }

    private struct Settled: Equatable {
        let sessionID: String
        let messages: [ChatMessageItem]
        let activities: [DSHToolActivity]
        let approvals: [DSHApprovalAudit]
        let isStreamingTurn: Bool
    }

    private var prior: (input: Input, settled: Settled, snapshot: Snapshot)?
    private(set) var settledBuildCount = 0

    func snapshot(for input: Input, cache: Bool) -> Snapshot {
        let previous = cache ? prior : nil
        if let previous, previous.input == input { return previous.snapshot }
        let sameSession = previous?.input.sessionID == input.sessionID
        let sessionActivities: [DSHToolActivity]
        if let previous, sameSession, previous.input.activities == input.activities {
            sessionActivities = previous.snapshot.sessionActivities
        } else {
            sessionActivities = input.activities.filter { $0.sessionId == input.sessionID }
        }
        let sessionAudits: [DSHApprovalAudit]
        if let previous, sameSession, previous.input.approvals == input.approvals {
            sessionAudits = previous.snapshot.sessionAudits
        } else {
            sessionAudits = input.approvals.filter { $0.sessionId == input.sessionID }
        }
        if let previous, sameSession,
           previous.input.messages == input.messages,
           previous.snapshot.sessionActivities == sessionActivities,
           previous.snapshot.sessionAudits == sessionAudits,
           previous.input.activeTurnID == input.activeTurnID,
           previous.input.showsApprovals == input.showsApprovals,
           previous.input.activeTurnAllID == input.activeTurnAllID,
           previous.input.cappedAfterSequence == input.cappedAfterSequence {
            prior = cache ? (input, previous.settled, previous.snapshot) : nil
            return previous.snapshot
        }
        var live: [DSHToolActivity] = []
        var old: [DSHToolActivity] = []
        for item in sessionActivities {
            if let active = input.activeTurnID, item.turnId == active {
                live.append(item)
            } else if let capped = input.cappedAfterSequence,
                      let turnAll = input.activeTurnAllID,
                      item.turnId == turnAll,
                      (item.callSequence ?? item.sequence ?? Int.max) > capped {
                live.append(item)
            } else {
                old.append(item)
            }
        }
        let settled = Settled(sessionID: input.sessionID, messages: input.messages,
                              activities: old, approvals: input.showsApprovals ? sessionAudits : [],
                              isStreamingTurn: input.activeTurnID != nil)
        let rows: [ChatTranscriptRow]
        let reusedStepLayout: Bool
        if let previous, previous.settled == settled {
            rows = previous.snapshot.rows
            reusedStepLayout = true
        } else if let previous, let refreshed = Self.refreshToolReceipts(
            from: previous.settled, to: settled, rows: previous.snapshot.rows
        ) {
            rows = refreshed
            reusedStepLayout = true
        } else {
            rows = Self.buildSettled(settled)
            reusedStepLayout = false
            settledBuildCount += 1
        }
        let count: Int
        if let previous, sameSession, previous.input.messages == input.messages {
            count = previous.snapshot.turnCount
        } else {
            count = input.messages.reduce(0) { $0 + ($1.role == "user" ? 1 : 0) }
        }
        let knownTools = Set(old.map(\.id))
        let decoratedAudits = settled.approvals.filter {
            if let tool = $0.toolActivityId { return knownTools.contains(tool) && $0.outcome != "unknown" }
            return false
        }
        let linkedAudits = Dictionary(grouping: decoratedAudits) { $0.toolActivityId ?? "" }
        let approvalSummaries = linkedAudits.mapValues { $0.map(\.outcomeLabel).joined(separator: " · ") }
        let maxSeq = sessionActivities.lazy.compactMap(\.sequence).max()
        let runningTurns = Set(sessionActivities.lazy.filter { $0.phase == "started" }.compactMap(\.turnId))
        let dayDividers: [String: String] = reusedStepLayout
            ? previous?.snapshot.dayDividerLabelsByRowID ?? Self.computeDayDividers(rows: rows)
            : Self.computeDayDividers(rows: rows)
        let steps = reusedStepLayout ? previous?.snapshot.steps ?? [] : ChatTimelineStep.latestTurn(in: rows)
        let stepNumbers: [String: Int] = reusedStepLayout ? previous?.snapshot.stepNumbers ?? [:]
            : Dictionary(steps.map { ($0.id, $0.number) }, uniquingKeysWith: { first, _ in first })
        let toolStepNumbers: [String: Int] = reusedStepLayout ? previous?.snapshot.toolStepNumbers ?? [:]
            : Dictionary(steps.compactMap { step in step.toolID.map { ($0, step.number) } },
                         uniquingKeysWith: { first, _ in first })
        let chrome = reusedStepLayout ? previous?.snapshot.replyChrome ?? ReplyChrome(rows: rows) : ReplyChrome(rows: rows)
        let receipts = Self.toolReceiptsByUserMessage(rows: rows, liveActivities: live)
        let navigation = ToolNavigation(chrome.latestUserID.flatMap { receipts[$0] } ?? [])
        let result = Snapshot(navigation: navigation, rows: rows, sessionActivities: sessionActivities, sessionAudits: sessionAudits,
                              liveActivities: live,
                              toolReceiptsByUserMessage: receipts,
                              linkedAuditsByToolID: linkedAudits,
                              approvalSummariesByToolID: approvalSummaries,
                              maxActivitySequence: maxSeq,
                              runningTurnIDs: runningTurns,
                              dayDividerLabelsByRowID: dayDividers,
                              turnCount: count, steps: steps, stepNumbers: stepNumbers,
                              toolStepNumbers: toolStepNumbers,
                              replyChrome: chrome)
        // Never retain another copy of a private transcript past this render.
        prior = cache ? (input, settled, result) : nil
        return result
    }

    private static func computeDayDividers(rows: [ChatTranscriptRow]) -> [String: String] {
        let cal = Calendar.current
        let nowYear = cal.component(.year, from: Date())
        var uniqueDays = Set<Date>()
        var firstRowForDay: [(rowID: String, day: Date)] = []
        var lastDay: Date?
        for row in rows {
            guard case .message(let msg) = row, msg.timestamp > .distantPast else { continue }
            let day = cal.startOfDay(for: msg.timestamp)
            if day != lastDay {
                firstRowForDay.append((row.id, day))
                uniqueDays.insert(day)
                lastDay = day
            }
        }
        guard uniqueDays.count >= 2 || (uniqueDays.count == 1 && !cal.isDateInToday(firstRowForDay[0].day)) else {
            return [:]
        }
        var out: [String: String] = [:]
        out.reserveCapacity(firstRowForDay.count)
        for entry in firstRowForDay {
            let label: String
            if cal.isDateInToday(entry.day) {
                label = "今天"
            } else if cal.isDateInYesterday(entry.day) {
                label = "昨天"
            } else if cal.component(.year, from: entry.day) == nowYear {
                label = entry.day.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits))
            } else {
                label = entry.day.formatted(.dateTime.year().month(.defaultDigits).day(.defaultDigits))
            }
            out[entry.rowID] = label
        }
        return out
    }

    private static func refreshToolReceipts(from old: Settled, to new: Settled,
                                            rows: [ChatTranscriptRow]) -> [ChatTranscriptRow]? {
        guard old.sessionID == new.sessionID, old.messages == new.messages,
              old.approvals == new.approvals, old.activities.count == new.activities.count,
              old.isStreamingTurn == new.isStreamingTurn else { return nil }
        let replacements = Dictionary(new.activities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard replacements.count == new.activities.count, old.activities.allSatisfy({ prior in
            guard let updated = replacements[prior.id] else { return false }
            return prior.toolName == updated.toolName && prior.turnId == updated.turnId && prior.parentCallId == updated.parentCallId
                && prior.intent?.summary == updated.intent?.summary
                && prior.timestamp == updated.timestamp
                && (prior.callSequence ?? prior.sequence) == (updated.callSequence ?? updated.sequence)
        }) else { return nil }
        // A pair can become two independent rows once both receipts arrive.
        for row in rows {
            if case .toolBurst(let pair) = row, pair.count == 2,
               separatePair(pair.compactMap({ replacements[$0.id] })) { return nil }
        }
        return rows.map { row in
            switch row {
            case .tool(let activity):
                return .tool(replacements[activity.id] ?? activity)
            case .toolBurst(let activities):
                return .toolBurst(activities.map { replacements[$0.id] ?? $0 })
            case .worklog(let group):
                return .worklog(group.replacingTools(with: replacements))
            default:
                return row
            }
        }
    }

    private static func buildSettled(_ input: Settled) -> [ChatTranscriptRow] {
        var all = input.messages.filter { item in
            item.role != "assistant" || !item.reasoning.isEmpty || item.incomplete == true || item.retried == true
                || item.historyPreview == true
                || DSChatControlText.hasVisibleAssistantContent(item.content)
        }.map(ChatTranscriptRow.message)
        all.reserveCapacity(all.count + input.activities.count + input.approvals.count)
        all.append(contentsOf: input.activities.lazy.map(ChatTranscriptRow.tool))
        let toolIDs = Set(input.activities.map(\.id))
        all.append(contentsOf: input.approvals.lazy.filter { audit in
            guard let toolID = audit.toolActivityId, audit.outcome != "unknown" else { return true }
            return !toolIDs.contains(toolID)
        }.map(ChatTranscriptRow.approval))
        let sorted = ChatTimelineOrdering.ordered(all) {
            .init(id: $0.id, sequence: $0.sequence, timestamp: $0.timestamp)
        }
        // Keep each invocation separately addressable, while presenting adjacent
        // tool receipts as one collapsible group and folding multi-step completed
        // thinking + tool preambles above the final assistant reply into a worklog.
        return coalesceSettledWorklogs(coalesceToolBursts(sorted), isStreamingTurn: input.isStreamingTurn)
    }

    private static func isPreambleProcessRow(_ row: ChatTranscriptRow, allowIncompleteReasoning: Bool = false) -> Bool {
        switch row {
        case .tool, .toolBurst:
            return true
        case .message(let item):
            return item.role == "assistant"
                && !item.reasoning.isEmpty
                && (allowIncompleteReasoning || item.incomplete != true)
                && item.historyPreview != true
                && !DSChatControlText.hasVisibleAssistantContent(item.content)
        case .worklog, .approval:
            return false
        }
    }

    /// Folds multi-step intermediate thinking + tool chains that precede a final
    /// visible assistant reply (or a stopped/interrupted turn boundary) into one expandable worklog row.
    static func coalesceSettledWorklogs(_ rows: [ChatTranscriptRow], isStreamingTurn: Bool = false) -> [ChatTranscriptRow] {
        var result: [ChatTranscriptRow] = []
        var preamble: [ChatTranscriptRow] = []
        result.reserveCapacity(rows.count)

        func flushPreamble(foldIfEligible: Bool) {
            guard !preamble.isEmpty else { return }
            if foldIfEligible {
                let group = ChatWorklogGroup.build(from: preamble)
                let hasMixedProcess = group.thinkingCount >= 1 && group.toolCount >= 1 && preamble.count >= 2
                if preamble.count >= 3 || hasMixedProcess {
                    result.append(.worklog(group))
                    preamble.removeAll(keepingCapacity: true)
                    return
                }
            }
            result.append(contentsOf: preamble)
            preamble.removeAll(keepingCapacity: true)
        }

        func preambleHasRunningTool() -> Bool {
            preamble.contains { row in
                switch row {
                case .tool(let activity): return !["completed", "failed"].contains(activity.phase)
                case .toolBurst(let items): return items.contains { !["completed", "failed"].contains($0.phase) }
                default: return false
                }
            }
        }

        for row in rows {
            if isPreambleProcessRow(row, allowIncompleteReasoning: !isStreamingTurn) {
                preamble.append(row)
                continue
            }
            if case .message(let item) = row, item.role == "assistant",
               DSChatControlText.hasVisibleAssistantContent(item.content) {
                flushPreamble(foldIfEligible: true)
                result.append(row)
            } else if case .message(let item) = row, item.role == "user" {
                flushPreamble(foldIfEligible: !preambleHasRunningTool())
                result.append(row)
            } else {
                flushPreamble(foldIfEligible: false)
                result.append(row)
            }
        }
        flushPreamble(foldIfEligible: !isStreamingTurn && !preambleHasRunningTool())
        return result
    }

    /// Returns true when a single settled `.worklog` row in this user turn already accounts for
    /// every tool receipt in `receipts`, allowing the redundant top `ChatTurnToolSummary` line to hide.
    static func singleWorklogCoversTurn(userMessageID: String, receipts: [DSHToolActivity], in rows: [ChatTranscriptRow]) -> Bool {
        guard !receipts.isEmpty,
              let startIdx = rows.firstIndex(where: {
                  if case .message(let msg) = $0 { return msg.id == userMessageID }
                  return false
              }) else { return false }
        var worklogGroups: [ChatWorklogGroup] = []
        for row in rows.dropFirst(startIdx + 1) {
            if case .message(let msg) = row, msg.role == "user" { break }
            if case .worklog(let group) = row {
                worklogGroups.append(group)
            }
        }
        guard worklogGroups.count == 1, let only = worklogGroups.first else { return false }
        let coveredIDs = Set(only.activities.map(\.id))
        return receipts.allSatisfy { coveredIDs.contains($0.id) }
    }

    private static func overlaps(_ lhs: DSHToolActivity, _ rhs: DSHToolActivity) -> Bool {
        if let end = lhs.sequence, let start = rhs.callSequence, let call = lhs.callSequence, end > call {
            return end > start
        }
        return (lhs.finishedAt ?? .distantPast) > (rhs.startedAt ?? rhs.timestamp)
    }

    static func canGroup(_ lhs: DSHToolActivity, _ rhs: DSHToolActivity) -> Bool {
        lhs.sessionId == rhs.sessionId
            && lhs.turnId == rhs.turnId
            && lhs.parentCallId == rhs.parentCallId
            && (lhs.toolName == rhs.toolName || lhs.parentCallId != nil ||
                overlaps(lhs, rhs))
    }

    struct ReceiptGroup: Identifiable {
        let id: String
        var items: [DSHToolActivity]
    }

    static func groupReceipts(_ items: [DSHToolActivity]) -> [ReceiptGroup] {
        var groups: [ReceiptGroup] = []
        for item in items {
            if let previous = groups.last?.items.last, canGroup(previous, item) {
                groups[groups.count - 1].items.append(item)
            } else {
                groups.append(ReceiptGroup(id: item.id, items: [item]))
            }
        }
        return groups.flatMap { group -> [ReceiptGroup] in
            guard separatePair(group.items) else { return [group] }
            return group.items.map { ReceiptGroup(id: $0.id, items: [$0]) }
        }
    }

    private static func separatePair(_ items: [DSHToolActivity]) -> Bool {
        items.count == 2 && items.allSatisfy { $0.phase == "completed" && $0.parentCallId == nil }
            && !overlaps(items[0], items[1])
    }

    private static func coalesceToolBursts(_ rows: [ChatTranscriptRow]) -> [ChatTranscriptRow] {
        var result: [ChatTranscriptRow] = []
        var pending: [DSHToolActivity] = []
        result.reserveCapacity(rows.count)

        func flushPending() {
            guard !pending.isEmpty else { return }
            if separatePair(pending) { result.append(contentsOf: pending.map(ChatTranscriptRow.tool)) }
            else { result.append(pending.count == 1 ? .tool(pending[0]) : .toolBurst(pending)) }
            pending.removeAll(keepingCapacity: true)
        }

        for row in rows {
            if case .tool(let activity) = row {
                if let previous = pending.last, !Self.canGroup(previous, activity) { flushPending() }
                pending.append(activity)
            } else {
                flushPending()
                result.append(row)
            }
        }
        flushPending()
        return result
    }
}
