// DS-Bot local layout diagnostic based on observable size samples, without UI side effects.
import Foundation

/// Finds a rapid A/B size oscillation. A view may use the result for local diagnostics;
/// it should continue laying out normally. Keep one value per watched view and
/// pass monotonic timestamps (e.g. ProcessInfo.processInfo.systemUptime).
struct LayoutLoopGuard {
    private var lastSize: CGSize?
    private var lastSampleTime: TimeInterval?
    private var firstSize: CGSize?
    private var secondSize: CGSize?
    private var expectsFirst = true
    private var transitions: [TimeInterval] = []
    private var reported = false

    private static let tolerance: CGFloat = 0.5
    private static let quietPeriod: TimeInterval = 0.25
    private static let burstWindow: TimeInterval = 0.18
    private static let transitionsToReport = 8

    /// Returns true once per burst. Repeated identical samples and continuous resizes
    /// are not alternating layouts. Input, reports, and timing never leave this value.
    mutating func record(_ size: CGSize, at time: TimeInterval) -> Bool {
        guard time.isFinite, size.width.isFinite, size.height.isFinite,
              size.width >= 0, size.height >= 0 else {
            self = Self()
            return false
        }

        if let lastSampleTime {
            if time == lastSampleTime { return false }
            if time < lastSampleTime || time - lastSampleTime > Self.quietPeriod { reset() }
        }
        // Duplicate callbacks do not keep an old oscillation alive.
        if let lastSize, Self.close(lastSize, size) {
            return false
        }
        guard let firstSize else {
            restart(at: size, time: time)
            return false
        }

        guard let secondSize else {
            // Require separation larger than the combined jitter tolerance.
            guard !Self.close(firstSize, size, tolerance: Self.tolerance * 2) else { return false }
            self.secondSize = size
            lastSize = size
            lastSampleTime = time
            transitions.append(time)
            return false
        }

        let expected = expectsFirst ? firstSize : secondSize
        guard Self.close(expected, size) else {
            restart(at: size, time: time)
            return false
        }

        lastSize = size
        lastSampleTime = time
        expectsFirst.toggle()
        guard !reported else { return false }
        transitions.removeAll { time - $0 > Self.burstWindow }
        transitions.append(time)
        guard transitions.count >= Self.transitionsToReport else { return false }
        reported = true
        return true
    }

    mutating func reset() {
        self = Self()
    }

    private mutating func restart(at size: CGSize, time: TimeInterval) {
        self = Self()
        firstSize = size
        lastSize = size
        lastSampleTime = time
    }

    private static func close(_ lhs: CGSize, _ rhs: CGSize, tolerance: CGFloat = LayoutLoopGuard.tolerance) -> Bool {
        abs(lhs.width - rhs.width) <= tolerance && abs(lhs.height - rhs.height) <= tolerance
    }
}
