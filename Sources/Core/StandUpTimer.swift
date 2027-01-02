import Foundation

struct StandUpSettings: Codable, Equatable {
    static let defaultInterval: TimeInterval = 30 * 60

    var isEnabled = true
    /// Seconds of continuous sitting before a stand-up and stretch reminder.
    var interval: TimeInterval = defaultInterval
}

struct StandUpStatus: Equatable {
    /// Continuous sitting time accumulated since the last break, in seconds.
    var sittingTime: TimeInterval = 0
    /// Target interval in seconds.
    var interval: TimeInterval = StandUpSettings.defaultInterval
    /// Whether a break reminder has fired and the user hasn't taken a break yet.
    var isDue = false
    /// Whether the user is currently seen at the desk.
    var isPresent = false

    var progress: Double {
        guard interval > 0 else { return 0 }
        return min(sittingTime / interval, 1)
    }

    var remaining: TimeInterval {
        max(0, interval - sittingTime)
    }
}

/// Tracks continuous time at the desk and reminds the user to stand up and stretch.
struct StandUpTimer {
    /// Continuous time away from the camera that counts as a break and resets the timer.
    static let breakDuration: TimeInterval = 60
    /// A gap longer than the longest check-in interval means sleep, screen lock, or extended absence.
    static let staleGap: TimeInterval = 180
    static let snoozeDuration: TimeInterval = 10 * 60

    static let suggestions = [
        "Stand up for a minute — try a quick hip flexor stretch and roll your shoulders back.",
        "Take a brief standing break and open up your chest with a gentle thoracic twist.",
        "Step away from the screen, stand tall, and stretch your hips and upper back."
    ]

    private(set) var sittingTime: TimeInterval = 0
    private(set) var isPresent = false
    private(set) var isDue = false
    private var awayTime: TimeInterval = 0
    private var lastUpdate: TimeInterval?
    private var lastAlertSittingTime: TimeInterval?
    private var snoozeTarget: TimeInterval?
    private var hasNotified = false
    private var alertIndex = 0

    mutating func update(
        isFacePresent: Bool, quietReason: String?, settings: StandUpSettings, now: TimeInterval
    ) -> (status: StandUpStatus?, event: EngineEvent?) {
        guard settings.isEnabled, settings.interval > 0 else {
            let wasNotified = hasNotified
            reset()
            return (nil, wasNotified ? .standUpCleared : nil)
        }

        let dt = lastUpdate.map { max(now - $0, 0) } ?? 0
        lastUpdate = now

        if dt >= Self.staleGap {
            let wasNotified = hasNotified
            reset()
            lastUpdate = now
            isPresent = isFacePresent && quietReason == nil
            return (status(interval: settings.interval), wasNotified ? .standUpCleared : nil)
        }

        if quietReason != nil {
            isPresent = false
            return (status(interval: settings.interval), nil)
        }

        if isFacePresent {
            if isPresent {
                sittingTime += dt
            } else {
                isPresent = true
            }
            awayTime = 0

            let dueNow: Bool
            if let snoozeTarget {
                dueNow = sittingTime >= snoozeTarget
            } else if let lastAlertSittingTime {
                dueNow = sittingTime - lastAlertSittingTime >= settings.interval
            } else {
                dueNow = sittingTime >= settings.interval
            }

            if dueNow {
                lastAlertSittingTime = sittingTime
                snoozeTarget = nil
                isDue = true
                hasNotified = true
                let minutes = max(1, Int((sittingTime / 60).rounded()))
                let suggestion = Self.suggestions[alertIndex % Self.suggestions.count]
                alertIndex += 1
                return (
                    status(interval: settings.interval),
                    .standUpReminder(minutes: minutes, suggestion: suggestion)
                )
            }
            return (status(interval: settings.interval), nil)
        } else {
            if !isPresent {
                awayTime += dt
                if awayTime >= Self.breakDuration {
                    let wasNotified = hasNotified
                    reset()
                    lastUpdate = now
                    return (status(interval: settings.interval), wasNotified ? .standUpCleared : nil)
                }
            } else {
                isPresent = false
                awayTime = 0
            }
            return (status(interval: settings.interval), nil)
        }
    }

    /// Pauses sitting accumulation across a temporary interruption (e.g. screen lock) without resetting.
    mutating func pause() {
        isPresent = false
        lastUpdate = nil
    }

    mutating func acknowledgeBreak() {
        reset()
    }

    mutating func snooze(for duration: TimeInterval = StandUpTimer.snoozeDuration) {
        snoozeTarget = sittingTime + duration
        isDue = false
        hasNotified = false
    }

    mutating func reset() {
        sittingTime = 0
        awayTime = 0
        isPresent = false
        isDue = false
        lastUpdate = nil
        lastAlertSittingTime = nil
        snoozeTarget = nil
        hasNotified = false
    }

    private func status(interval: TimeInterval) -> StandUpStatus {
        StandUpStatus(sittingTime: sittingTime, interval: interval, isDue: isDue, isPresent: isPresent)
    }
}
