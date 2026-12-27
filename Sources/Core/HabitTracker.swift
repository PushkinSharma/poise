import Foundation

/// Turns a stream of noisy scores into rare, deliberate alerts for one habit.
struct HabitTracker {
    /// A habit starts counting at 1.0 and keeps counting until it falls below this.
    static let releaseScore = 0.75
    static let recoveryTime: TimeInterval = 4
    static let cooldown: TimeInterval = 60
    static let absenceReset: TimeInterval = 8
    /// How long after the previous alert to remind again if nothing improved. Then stay silent.
    static let reminderIntervals: [TimeInterval] = [180, 600]

    /// The camera only rests while nothing is being counted, so after a longer gap old counts are stale.
    static let staleAfter: TimeInterval = 10

    private(set) var accumulated: TimeInterval = 0
    private(set) var isBad = false
    /// Alerts sent for the current stretch of bad posture.
    private(set) var alertCount = 0
    private var lastAlertAt = -TimeInterval.infinity
    private var goodTime: TimeInterval = 0
    private var uncountedTime: TimeInterval = 0
    private var lastUpdate: TimeInterval?

    mutating func update(_ reading: Reading, delay: TimeInterval, now: TimeInterval) {
        // Cap the step so a stalled camera or sleeping Mac never counts as bad time.
        if alertCount == 0, now - (lastUpdate ?? now) > Self.staleAfter { endEpisode() }
        let step = min(max(now - (lastUpdate ?? now), 0), 1)
        lastUpdate = now

        guard case .score(let score, _) = reading else {
            uncountedTime += step
            if uncountedTime >= Self.absenceReset { endEpisode() }
            return
        }
        uncountedTime = 0
        isBad = score >= (isBad ? Self.releaseScore : 1)

        if isBad {
            goodTime = 0
            accumulated = min(accumulated + step, delay)
        } else {
            goodTime += step
            accumulated = max(0, accumulated - 3 * step)
            if goodTime >= Self.recoveryTime { endEpisode() }
        }
    }

    /// Whether the camera should stay on: something is building up, or an alerted habit may be over.
    var needsCloserLook: Bool { alertCount == 0 ? accumulated > 0 || isBad : !isBad }

    func isDue(delay: TimeInterval, now: TimeInterval) -> Bool {
        guard isBad, accumulated >= delay else { return false }
        let sinceLast = now - lastAlertAt
        if alertCount == 0 { return sinceLast >= Self.cooldown }
        guard alertCount <= Self.reminderIntervals.count else { return false }
        return sinceLast >= Self.reminderIntervals[alertCount - 1]
    }

    mutating func markAlerted(now: TimeInterval) {
        alertCount += 1
        lastAlertAt = now
    }

    private mutating func endEpisode() {
        accumulated = 0
        isBad = false
        alertCount = 0
    }
}
