import Foundation

/// Turns each camera check into one yes-or-no answer: was the mouth resting open?
///
/// Counting frames instead would exaggerate, because the camera stays on longer while the mouth is open.
struct MouthSampler {
    /// Long enough to rule out a word or a breath.
    static let minimumOpenTime: TimeInterval = 4
    /// With the camera always on, one sample is taken per slot.
    static let slot: TimeInterval = 30

    private var startedAt: TimeInterval?
    private var sawMouth = false
    private var wasOpen = false

    /// Returns a sample when a slot is over.
    mutating func observe(_ status: HabitStatus?, delay: TimeInterval, now: TimeInterval) -> Bool? {
        let start = startedAt ?? now
        startedAt = start
        if let status, case .score = status.reading {
            sawMouth = true
            if status.isBad, status.progress * delay >= Self.minimumOpenTime { wasOpen = true }
        }
        return now - start >= Self.slot ? finish() : nil
    }

    /// Ends the current check. Returns nil when the mouth was never clearly visible.
    mutating func finish() -> Bool? {
        defer { self = MouthSampler() }
        return sawMouth ? wasOpen : nil
    }
}

struct MouthDay: Codable, Equatable {
    var checks = 0
    var open = 0
}

/// How often the mouth was open, per calendar day.
struct MouthTrend: Codable, Equatable {
    /// Below this a day says more about chance than about the habit.
    static let minimumChecks = 20
    private static let daysKept = 366

    /// Keyed by "2026-12-27".
    private(set) var days: [String: MouthDay] = [:]

    mutating func add(isOpen: Bool, on date: Date, calendar: Calendar = .current) {
        var day = days[Self.key(date, calendar)] ?? MouthDay()
        day.checks += 1
        if isOpen { day.open += 1 }
        days[Self.key(date, calendar)] = day
        if days.count > Self.daysKept, let oldest = days.keys.min() { days[oldest] = nil }
    }

    /// Share of checks with an open mouth over `count` days ending on `date`, or nil with too little data.
    func share(days count: Int, endingOn date: Date, calendar: Calendar = .current) -> Double? {
        let total = (0..<count).reduce(into: MouthDay()) { total, offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: date),
                  let day = days[Self.key(date, calendar)] else { return }
            total.checks += day.checks
            total.open += day.open
        }
        return total.checks >= Self.minimumChecks ? Double(total.open) / Double(total.checks) : nil
    }

    func day(_ date: Date, calendar: Calendar = .current) -> MouthDay? { days[Self.key(date, calendar)] }

    private static func key(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
