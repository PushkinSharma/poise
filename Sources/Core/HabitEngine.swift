import Foundation

struct EngineConfig {
    var habits: [Habit: HabitSettings] = Dictionary(
        uniqueKeysWithValues: Habit.allCases.map { ($0, HabitSettings(delay: $0.defaultDelay)) }
    )
    /// Good posture for each screen the user looks at.
    var baselines: [Baseline] = []
    /// Postures the user has judged.
    var examples: [PostureExample] = []
    var standUp = StandUpSettings()
}

struct HabitStatus: Equatable {
    var reading: Reading
    /// How far along the delay before an alert, 0...1.
    var progress: Double
    var isBad: Bool
}

enum EngineEvent: Equatable {
    case alert(Habit, detail: String?, suggestRecalibration: Bool)
    case recovered(Habit)
    case screenMoved
    case standUpReminder(minutes: Int, suggestion: String)
    case standUpCleared
}

struct EngineOutput {
    var statuses: [Habit: HabitStatus] = [:]
    var standUp: StandUpStatus?
    var events: [EngineEvent] = []
    var features: Features?
    /// Which of the calibrated screens the head is pointing at.
    var screen: Int?
    /// The current posture relative to the main screen's calibration.
    var signature: PostureSignature?
    /// The user's own verdict, when the current posture matches one of their examples.
    var match: Verdict?
    /// The app's opinion of the current posture, ignoring examples.
    var guess = Verdict.good
    var problem: String?
    /// False when the camera can rest until the next check.
    var needsCloserLook = false
}

/// Everything between "what the camera saw" and "should we interrupt the user". No I/O, no clock.
struct HabitEngine {
    static let smoothingSamples = 5
    static let alertSpacing: TimeInterval = 30
    private static let staleAfter: TimeInterval = 3

    var config = EngineConfig()

    private var recent: [Features] = []
    private var mouth = MouthScorer()
    private var trackers: [Habit: HabitTracker] = [:]
    private var standUp = StandUpTimer()
    private var lastAlertAt = -TimeInterval.infinity
    private var lastFrameAt = -TimeInterval.infinity
    private var screenMovedSince: TimeInterval?
    private var didReportScreenMoved = false

    /// `quietReason` pauses all counting, for example during a call.
    mutating func process(
        _ frame: Frame, lidAngle: Double?, quietReason: String?, now: TimeInterval
    ) -> EngineOutput {
        var output = EngineOutput()
        var readings: [Habit: Reading] = [:]
        if now - lastFrameAt > Self.staleAfter {
            recent = []
            mouth.reset()
        }
        lastFrameAt = now

        switch frame {
        case .unusable(let reason):
            recent = []
            mouth.reset()
            output.problem = reason
            for habit in Habit.allCases { readings[habit] = .notCounted(reason) }
        case .face(let raw, let handNearMouth):
            recent = (recent + [raw]).suffix(Self.smoothingSamples)
            let smoothed = Features.median(of: recent) ?? raw
            output.features = smoothed
            output.screen = PostureScorer.nearestScreen(smoothed, in: config.baselines)
            readings = self.readings(raw, smoothed, handNearMouth, lidAngle, now)
            output.guess = PostureLibrary.guess(from: readings)
            if let main = config.baselines.first,
               let signature = PostureScorer(baseline: main, lidAngle: lidAngle).signature(of: smoothed) {
                output.signature = signature
                output.match = PostureLibrary.match(signature, examples: config.examples, calibrated: calibratedSignatures)
                if let match = output.match { PostureLibrary.apply(match, to: &readings) }
            }
        }
        if let quietReason {
            output.problem = quietReason
            for habit in Habit.allCases { readings[habit] = .notCounted(quietReason) }
        }

        for habit in Habit.allCases {
            guard let settings = config.habits[habit], settings.isEnabled else {
                trackers[habit] = nil
                continue
            }
            let reading = readings[habit] ?? .notCounted("Calibrate first")
            var tracker = trackers[habit] ?? HabitTracker()
            let wasAlerted = tracker.alertCount > 0
            tracker.update(reading, delay: settings.delay, now: now)
            if wasAlerted, tracker.alertCount == 0 { output.events.append(.recovered(habit)) }
            trackers[habit] = tracker
            output.statuses[habit] = HabitStatus(
                reading: reading,
                progress: tracker.accumulated / settings.delay,
                isBad: tracker.isBad
            )
        }

        if quietReason == nil {
            if let alert = nextAlert(readings, now) { output.events.append(alert) }
            if screenMovedNeedsReport(lidAngle, now) { output.events.append(.screenMoved) }
            output.needsCloserLook = trackers.values.contains(where: \.needsCloserLook)
        }
        let isFacePresent: Bool
        if case .face = frame { isFacePresent = true } else { isFacePresent = false }
        let standUpResult = standUp.update(
            isFacePresent: isFacePresent, quietReason: quietReason, settings: config.standUp, now: now
        )
        output.standUp = standUpResult.status
        if let standUpEvent = standUpResult.event { output.events.append(standUpEvent) }
        return output
    }

    mutating func acknowledgeStandUpBreak() {
        standUp.acknowledgeBreak()
    }

    mutating func snoozeStandUpBreak(for duration: TimeInterval = StandUpTimer.snoozeDuration) {
        standUp.snooze(for: duration)
    }

    mutating func pauseStandUpTimer() {
        standUp.pause()
    }

    mutating func resetStandUpTimer() {
        standUp.reset()
    }

    /// The good posture for every screen, as seen from the main one.
    var calibratedSignatures: [PostureSignature] {
        guard let main = config.baselines.first else { return [] }
        return config.baselines.compactMap {
            PostureScorer(baseline: main, lidAngle: $0.lidAngle).signature(of: $0.features)
        }
    }

    private mutating func readings(
        _ raw: Features, _ smoothed: Features, _ handNearMouth: Bool, _ lidAngle: Double?, _ now: TimeInterval
    ) -> [Habit: Reading] {
        var readings: [Habit: Reading] = [:]
        readings[.mouthOpen] = mouth.reading(
            raw: raw, smoothed: smoothed, handNearMouth: handNearMouth,
            baseline: PostureScorer.nearestScreen(smoothed, in: config.baselines).map { config.baselines[$0].features },
            tolerance: config.habits[.mouthOpen]?.toleranceFactor ?? 1, now: now
        )
        if !config.baselines.isEmpty {
            for habit in Habit.allCases where habit.needsCalibration {
                readings[habit] = PostureScorer.reading(
                    for: habit, smoothed, screens: config.baselines, lidAngle: lidAngle,
                    tolerance: config.habits[habit]?.toleranceFactor ?? 1
                )
            }
        }
        return readings
    }

    /// At most one alert at a time, for whichever due habit is furthest past its threshold.
    private mutating func nextAlert(_ readings: [Habit: Reading], _ now: TimeInterval) -> EngineEvent? {
        guard now - lastAlertAt >= Self.alertSpacing else { return nil }
        let due = Habit.allCases.compactMap { habit -> (habit: Habit, score: Double, detail: String?)? in
            guard let settings = config.habits[habit],
                  trackers[habit]?.isDue(delay: settings.delay, now: now) == true,
                  case .score(let score, let detail)? = readings[habit] else { return nil }
            return (habit, score, detail)
        }
        guard let worst = due.max(by: { $0.score < $1.score }) else { return nil }

        lastAlertAt = now
        // Slouching usually drags the other posture scores along, so one alert covers all of them.
        let covered = worst.habit.needsCalibration ? due.map(\.habit).filter(\.needsCalibration) : [worst.habit]
        for habit in covered { trackers[habit]?.markAlerted(now: now) }
        let isLastReminder = (trackers[worst.habit]?.alertCount ?? 0) > HabitTracker.reminderIntervals.count
        return .alert(
            worst.habit, detail: worst.detail,
            suggestRecalibration: isLastReminder && worst.habit.needsCalibration
        )
    }

    private mutating func screenMovedNeedsReport(_ lidAngle: Double?, _ now: TimeInterval) -> Bool {
        guard !config.baselines.isEmpty,
              config.habits.contains(where: { $0.key.needsCalibration && $0.value.isEnabled }),
              config.baselines.allSatisfy({ PostureScorer(baseline: $0, lidAngle: lidAngle).screenMovedTooFar }) else {
            screenMovedSince = nil
            didReportScreenMoved = false
            return false
        }
        let since = screenMovedSince ?? now
        screenMovedSince = since
        guard !didReportScreenMoved, now - since >= 60 else { return false }
        didReportScreenMoved = true
        return true
    }
}
