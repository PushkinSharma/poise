import Foundation

// Plain executable because Command Line Tools ship without XCTest. Run with `make test`.

var failures = 0
func check(_ condition: Bool, _ message: String, line: Int = #line) {
    if !condition { failures += 1 }
    print("\(condition ? "  ok  " : " FAIL ") \(message)\(condition ? "" : " (line \(line))")")
}

struct Noise: RandomNumberGenerator {
    var state: UInt64 = 42
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state ^ (state >> 31)
    }
}
var noise = Noise()
func jitter(_ amount: Double) -> Double { Double.random(in: -amount...amount, using: &noise) }

let upright = Features(
    eyeX: 0.9, eyeY: 0.62, scale: 0.12, roll: 0, yaw: 0, pitch: 5, lipGap: 0.04, mouthWidth: 0.8,
    shoulders: ShoulderFeatures(midY: 0.22, width: 0.75, tilt: 1)
)

func edited(_ edit: (inout Features) -> Void) -> Features {
    var features = upright
    edit(&features)
    return features
}

final class Session {
    var engine = HabitEngine()
    var now: TimeInterval = 1000
    var alerts: [(time: TimeInterval, habit: Habit, detail: String?, recalibrate: Bool)] = []
    var events: [EngineEvent] = []
    var last = EngineOutput()

    init(calibrated: Bool = true, lid: Double? = 108) {
        if calibrated { engine.config.baselines = [Baseline(features: upright, lidAngle: lid)] }
    }

    func step(_ frame: Frame, lid: Double? = 108, quiet: String? = nil) {
        last = engine.process(frame, lidAngle: lid, quietReason: quiet, now: now)
        events += last.events
        for case .alert(let habit, let detail, let recalibrate) in last.events {
            alerts.append((now, habit, detail, recalibrate))
        }
        now += 0.25
    }

    /// Plays a pose for a while with realistic landmark jitter.
    func hold(
        _ seconds: Double, _ pose: Features = upright, hand: Bool = false, lid: Double? = 108, quiet: String? = nil,
        vary: ((inout Features, Double) -> Void)? = nil
    ) {
        let start = now
        while now - start < seconds {
            var f = pose
            vary?(&f, now - start)
            f.eyeY += jitter(0.004); f.scale *= 1 + jitter(0.02); f.roll += jitter(1)
            f.yaw += jitter(2); f.pitch += jitter(2); f.lipGap = max(0, f.lipGap + jitter(0.012))
            f.shoulders?.midY += jitter(0.01); f.shoulders?.width *= 1 + jitter(0.03); f.shoulders?.tilt += jitter(2)
            step(.face(f, handNearMouth: hand), lid: lid, quiet: quiet)
        }
    }

    var habits: [Habit] { alerts.map(\.habit) }
}

let slouched = edited { $0.eyeY -= 0.13; $0.shoulders?.midY -= 0.07 }
let craned = edited { $0.scale *= 1.25; $0.eyeY += 0.02 }
let gaping = edited { $0.lipGap = 0.18 }

print("Catches the habits")
do {
    let s = Session(); s.hold(15, slouched); check(s.alerts.isEmpty, "slouch: silent before the delay")
    s.hold(15, slouched); check(s.habits == [.slouching], "slouch: exactly one alert after the delay")
}
do { let s = Session(); s.hold(40, craned); check(s.habits == [.headForward], "head forward") }
do {
    let s = Session(); s.engine.config.baselines[0].features.shoulders = nil
    s.hold(40, edited { $0.eyeY -= 0.13; $0.shoulders = nil })
    check(s.habits == [.slouching], "slouch: works with shoulders out of frame")
}
do { let s = Session(); s.hold(30, gaping); check(s.habits == [.mouthOpen], "mouth open") }
do { let s = Session(calibrated: false); s.hold(30, gaping); check(s.habits == [.mouthOpen], "mouth open: works before calibration") }
do {
    let s = Session(); s.hold(50, edited { $0.shoulders?.tilt = 15 })
    check(s.habits == [.shoulders] && s.alerts[0].detail == "Leaning to one side", "uneven shoulders")
}
do {
    let s = Session(); s.hold(50, edited { $0.shoulders?.midY += 0.13 })
    check(s.habits == [.shoulders] && s.alerts[0].detail == "Shoulders raised", "raised shoulders")
}

print("Stays quiet")
do { let s = Session(); s.hold(3600); check(s.alerts.isEmpty, "an hour of good posture with jitter") }
do {
    let s = Session()
    s.hold(300) { f, t in f.lipGap = 0.09 + 0.08 * sin(t * 9) + 0.03 * sin(t * 23) }
    check(s.alerts.isEmpty, "five minutes of talking")
}
do { let s = Session(); for _ in 0..<20 { s.hold(5, edited { $0.lipGap = 0.35 }); s.hold(20) }; check(s.alerts.isEmpty, "yawns") }
do { let s = Session(); s.hold(60, edited { $0.lipGap = 0.16; $0.mouthWidth = 1.0 }); check(s.alerts.isEmpty, "long toothy smile") }
do { let s = Session(); s.hold(60, gaping, hand: true); check(s.alerts.isEmpty, "hand near mouth") }
do { let s = Session(); for _ in 0..<30 { s.hold(8, slouched); s.hold(12) }; check(s.alerts.isEmpty, "brief dips to reach for things") }
do { let s = Session(); s.hold(120, edited { $0.yaw = 35; $0.eyeY -= 0.1 }); check(s.alerts.isEmpty, "looking at another screen") }
do { let s = Session(); s.hold(120, edited { $0.pitch = 32; $0.eyeY -= 0.1 }); check(s.alerts.isEmpty, "reading notes on the desk") }
do {
    let s = Session(); s.hold(120, edited { $0.scale *= 1.2; $0.shoulders?.width *= 1.2 })
    check(s.alerts.isEmpty, "chair pulled closer")
}
do {
    // Leaning back 12 cm in front of an upward-tilted camera.
    let s = Session(); s.hold(120, edited { $0.scale *= 0.85; $0.eyeY = 0.5 + (0.12 / 0.12 - 0.6) * 0.102 })
    check(s.alerts.isEmpty, "reclining")
}
do {
    // Opening the lid 5 degrees moves the whole picture down by about 0.11 frame heights.
    let moved = edited { $0.eyeY = 0.5 + 1.27 * tan(atan(0.12 / 1.27) - 5 * .pi / 180); $0.shoulders?.midY -= 0.11 }
    let s = Session(); s.hold(120, moved, lid: 113); check(s.alerts.isEmpty, "screen tilted 5 degrees")
    let blind = Session(lid: nil); blind.hold(120, moved, lid: nil)
    check(blind.habits.contains(.slouching), "(the same picture without a lid sensor would have alerted)")
    let slumped = Session(); slumped.hold(40, edited { $0.eyeY = moved.eyeY - 0.13 }, lid: 113)
    check(slumped.habits == [.slouching], "a real slouch is still caught after tilting the screen")
}
do {
    let s = Session(); s.hold(200, slouched, lid: 125)
    check(s.alerts.isEmpty && s.events == [.screenMoved], "screen moved a lot: one hint, no alerts")
}
do { let s = Session(); s.hold(300, slouched, quiet: "On a call"); s.hold(10, slouched); check(s.alerts.isEmpty, "during a call, and no pile-up right after") }
do {
    let s = Session(); s.hold(15, slouched); s.now += 3600; s.hold(3, slouched)
    check(s.alerts.isEmpty, "sleep does not count as slouching")
}
do {
    let s = Session(); for _ in 0..<40 { s.hold(12, slouched); for _ in 0..<40 { s.step(.unusable("No face")) } }
    check(s.alerts.isEmpty, "coming and going resets the count")
}

print("Monitor above a laptop")
do {
    // Sitting well and looking down: head tips 16 degrees, sinks 3 cm and comes 6 cm closer.
    let atMonitor = edited { $0.pitch = -10 }
    let atLaptop = edited { $0.pitch = 6; $0.eyeY -= 0.055; $0.scale *= 1.1 }
    func hunched(_ pose: Features) -> Features { var f = pose; f.pitch += 8; f.eyeY -= 0.12; f.scale *= 1.15; return f }
    func session() -> Session {
        let s = Session()
        s.engine.config.baselines = [atMonitor, atLaptop].map { Baseline(features: $0, lidAngle: 108) }
        return s
    }
    let working = session()
    for _ in 0..<40 { working.hold(40, atMonitor); working.hold(40, atLaptop) }
    check(working.alerts.isEmpty, "switching between screens for an hour with good posture")

    let hunching = session(); hunching.hold(40, hunched(atLaptop))
    check(hunching.alerts.count == 1 && hunching.last.screen == 1, "hunching over the laptop is caught")
    let slouching = session(); slouching.hold(40, edited { $0.pitch = -10; $0.eyeY -= 0.13 })
    check(slouching.habits == [.slouching] && slouching.last.screen == 0, "slouching at the monitor is caught")
    let between = session(); between.hold(60, edited { $0.pitch = -2; $0.eyeY -= 0.05; $0.scale *= 1.1 })
    check(between.alerts.isEmpty, "looking somewhere in between is given the benefit of the doubt")
}

print("Learns from marked postures")
do {
    func example(_ pose: Features, _ verdict: Verdict?) -> PostureExample {
        let main = PostureScorer(baseline: Baseline(features: upright, lidAngle: 108), lidAngle: 108)
        return PostureExample(signature: main.signature(of: pose)!, cameraID: "", capturedAt: Date(), guess: .good, verdict: verdict)
    }
    let mine = edited { $0.eyeY -= 0.1; $0.pitch = 12 }
    let subtle = edited { $0.eyeY -= 0.055; $0.scale *= 1.07; $0.pitch = 13 }

    var s = Session(); s.hold(60, mine); check(s.habits == [.slouching], "(flagged before teaching)")
    s = Session(); s.engine.config.examples = [example(mine, .good)]; s.hold(300, mine)
    check(s.alerts.isEmpty && s.last.match == .good, "a posture marked good is never flagged")
    s.hold(60, edited { $0.eyeY -= 0.2; $0.pitch = 12 }); check(s.habits == [.slouching], "a much deeper slouch still is")

    s = Session(); s.hold(60, subtle); check(s.alerts.isEmpty, "(subtle hunch missed before teaching)")
    s = Session(); s.engine.config.examples = [example(subtle, .bad(.headForward))]
    s.hold(40, subtle); check(s.habits == [.headForward], "a posture marked bad is flagged")
    s = Session(); s.engine.config.examples = [example(subtle, .bad(.headForward))]
    s.hold(3600); check(s.alerts.isEmpty, "an hour of calibrated posture stays quiet next to it")
    s = Session(); s.engine.config.examples = [example(mine, nil)]; s.hold(60, mine)
    check(s.habits == [.slouching], "unanswered examples change nothing")

    // The laptop moved: everything appears elsewhere and smaller, and the user recalibrated.
    func moved(_ f: Features) -> Features { var g = f; g.scale = 1 / (1 / f.scale + 2 / 1.27); g.eyeY = 0.5 + ((f.eyeY - 0.5) / f.scale - 0.5) * g.scale; g.shoulders = nil; return g }
    s = Session(); s.engine.config.baselines = [Baseline(features: moved(upright), lidAngle: 100)]
    s.engine.config.examples = [example(mine, .good)]; s.hold(60, moved(mine), lid: 100)
    check(s.alerts.isEmpty && s.last.match == .good, "examples survive moving the laptop and recalibrating")
}

print("Collects common postures")
do {
    let main = PostureScorer(baseline: Baseline(features: upright), lidAngle: nil)
    let known = [main.signature(of: upright)!]
    func collect(_ poses: [Features], minutes: Int) -> Int {
        var collector = PostureCollector(); var known = known; var photos = 0
        for check in 0..<(minutes * 2) {
            for frame in 0..<5 {
                var f = poses[check % poses.count]; f.eyeY += jitter(0.002); f.scale *= 1 + jitter(0.01); f.pitch += jitter(1)
                let s = main.signature(of: f)!
                if collector.observe(s, known: known, time: Double(check * 30) + Double(frame) * 0.25) { photos += 1; known.append(s) }
            }
        }
        return photos
    }
    check(collect([upright], minutes: 60) == 0, "calibrated posture is not collected")
    check(collect([slouched, upright, craned], minutes: 60) == 2, "two recurring postures give two photos, once each")
    check(collect([slouched], minutes: 2) == 0, "a passing posture is not collected")
}

print("Doesn't nag")
do {
    let s = Session(); s.hold(3600, slouched)
    check(s.alerts.count == 3, "an hour-long slouch gives one alert and two reminders")
    check(s.alerts.last?.recalibrate == true && s.alerts.first?.recalibrate == false, "only the last one suggests recalibrating")
}
do {
    let s = Session(); s.hold(25, slouched); s.hold(6); s.hold(25, slouched)
    check(s.alerts.count == 1, "cooldown after recovering")
    check(s.events.contains(.recovered(.slouching)), "recovery is reported")
    s.hold(60, slouched); check(s.alerts.count == 2, "slouching again alerts once the cooldown ends")
}
do {
    let s = Session(); s.hold(90, edited { $0.eyeY -= 0.13; $0.scale *= 1.25; $0.shoulders?.tilt = 20; $0.lipGap = 0.18 })
    let gaps = zip(s.alerts, s.alerts.dropFirst()).map { $1.time - $0.time }
    check(gaps.allSatisfy { $0 >= HabitEngine.alertSpacing }, "alerts are never back to back")
}
do {
    let mild = edited { $0.eyeY -= 0.09 }
    let s = Session(); for _ in 0..<2 { s.engine.config.habits[.slouching]?.reportFalseAlarm() }
    s.hold(60, mild)
    let strict = Session(); strict.hold(60, mild)
    check(s.alerts.isEmpty && strict.habits == [.slouching], "marking a false alarm loosens that habit")
}
do {
    let s = Session(); s.engine.config.habits[.slouching]?.isEnabled = false; s.hold(60, slouched)
    check(s.alerts.isEmpty && s.last.statuses[.slouching] == nil, "disabled habits stay off")
}

print("Camera check-ins")
/// Mimics the app: look briefly, rest for 30 seconds unless something needs a closer look.
func checkIns(_ s: Session, _ seconds: Double, _ pose: Features) -> Double {
    let end = s.now + seconds
    var cameraTime = 0.0
    while s.now < end {
        let start = s.now
        repeat { s.hold(0.25, pose) } while s.now < end && (s.now - start < 1.25 || s.last.needsCloserLook)
        cameraTime += s.now - start
        s.now += 30
    }
    return cameraTime / seconds
}
do {
    let s = Session(); let share = checkIns(s, 3600, upright)
    check(s.alerts.isEmpty && share < 0.05, "good posture: camera on \(Int((share * 100).rounded()))% of an hour, no alerts")
}
do {
    let s = Session(); let share = checkIns(s, 3600, slouched)
    check(s.alerts.count == 3 && share < 0.06, "long slouch: same three alerts, camera on \(Int((share * 100).rounded()))%")
}
do {
    let s = Session(); let start = s.now; _ = checkIns(s, 30, upright); _ = checkIns(s, 60, slouched)
    check(s.habits == [.slouching] && s.alerts[0].time - start < 85, "slouching between check-ins is caught at the next one")
    _ = checkIns(s, 60, upright); check(s.events.contains(.recovered(.slouching)), "recovery is noticed too")
}
do { let s = Session(); _ = checkIns(s, 120, gaping); check(s.habits == [.mouthOpen], "mouth open is caught") }
do { let s = Session(); s.hold(5, slouched, quiet: "On a call"); check(!s.last.needsCloserLook, "camera can rest during calls") }

print("Mouth trend")
do {
    func sample(_ pose: Features, _ seconds: Double, vary: ((inout Features, Double) -> Void)? = nil) -> Bool? {
        let s = Session(); var sampler = MouthSampler(); let start = s.now
        while s.now - start < seconds {
            let at = s.now - start
            s.hold(0.25, pose) { f, _ in vary?(&f, at) }
            if let done = sampler.observe(s.last.statuses[.mouthOpen], delay: 10, now: s.now) { return done }
        }
        return sampler.finish()
    }
    check(sample(upright, 2) == false, "closed mouth counts as closed")
    check(sample(gaping, 14) == true, "resting open mouth counts as open")
    check(sample(upright, 29, vary: { f, t in f.lipGap = 0.09 + 0.08 * sin(t * 9) }) == false, "talking counts as closed")
    check(sample(edited { $0.yaw = 60 }, 2) == nil, "a hidden mouth is not counted")

    var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
    let today = Date(timeIntervalSince1970: 1_798_000_000), lastWeek = today.addingTimeInterval(-8 * 86400)
    var trend = MouthTrend()
    for i in 0..<100 { trend.add(isOpen: i % 5 == 0, on: today, calendar: calendar); trend.add(isOpen: i % 2 == 0, on: lastWeek, calendar: calendar) }
    check(trend.share(days: 7, endingOn: today, calendar: calendar) == 0.2, "this week is averaged on its own")
    check(trend.share(days: 7, endingOn: lastWeek, calendar: calendar) == 0.5, "so is the week before")
    check(trend.share(days: 7, endingOn: today.addingTimeInterval(-30 * 86400), calendar: calendar) == nil, "no claim without data")
}

print("Calibration")
func calibrate(_ pose: Features) -> Calibrator.Progress {
    var calibrator = Calibrator(now: 0)
    var t = 0.0
    while true {
        t += 0.25
        let p = calibrator.add(.face(pose, handNearMouth: false), lidAngle: 100, focalLength: 1.27, now: t)
        if case .collecting = p { continue }
        return p
    }
}
if case .finished(let b) = calibrate(upright) { check(b.features == upright && b.lidAngle == 100, "saves a steady pose") } else { check(false, "saves a steady pose") }
check(calibrate(edited { $0.lipGap = 0.2 }) == .failed("Close your lips gently"), "rejects an open mouth")
check(calibrate(edited { $0.yaw = 40 }) == .failed("Face the screen"), "rejects a turned head")

print("Stand-up & stretch timer")
do {
    func reminders(in events: [EngineEvent]) -> [(minutes: Int, suggestion: String)] {
        events.compactMap {
            if case .standUpReminder(let minutes, let suggestion) = $0 { return (minutes, suggestion) }
            return nil
        }
    }

    // Continuous sitting: silent before 30 min, fires at 30 min and again at 60 min.
    let s = Session()
    s.hold(29 * 60 + 50)
    check(reminders(in: s.events).isEmpty, "silent before 30 minutes of continuous sitting")
    s.hold(20)
    let first = reminders(in: s.events)
    check(first.count == 1 && first[0].minutes == 30 && s.last.standUp?.isDue == true, "triggers at 30 minutes")
    s.hold(30 * 60)
    let second = reminders(in: s.events)
    check(second.count == 2 && second[1].minutes == 60, "reminds again after another 30 minutes of continuous sitting")
    check(second[0].suggestion != second[1].suggestion, "rotates stretch suggestions")

    // Works before posture calibration.
    let uncalibrated = Session(calibrated: false)
    uncalibrated.hold(30 * 60 + 5)
    check(reminders(in: uncalibrated.events).count == 1, "works before posture calibration")

    // Brief absence pauses without resetting; >= 60 s absence resets and clears notification.
    let away = Session()
    away.hold(25 * 60)
    for _ in 0..<(30 * 4) { away.step(.unusable("No face in view")) } // 30 s away
    away.hold(5 * 60 + 5)
    check(reminders(in: away.events).count == 1, "brief absence pauses timer without resetting")
    for _ in 0..<(65 * 4) { away.step(.unusable("No face in view")) } // 65 s away
    check(away.events.contains(.standUpCleared) && away.last.standUp?.sittingTime == 0 && away.last.standUp?.isDue == false, "leaving desk for a minute resets timer and clears reminder")

    // Leaving before 30 min resets sitting time so a fresh 30 min is required.
    let resetEarly = Session()
    resetEarly.hold(20 * 60)
    for _ in 0..<(65 * 4) { resetEarly.step(.unusable("No face in view")) }
    resetEarly.hold(20 * 60)
    check(reminders(in: resetEarly.events).isEmpty, "a minute away resets accumulated sitting time")
    resetEarly.hold(10 * 60 + 5)
    check(reminders(in: resetEarly.events).count == 1, "fires 30 minutes after returning from break")

    // Sleep / long gap resets timer and clears active reminder.
    let slept = Session()
    slept.hold(30 * 60 + 5)
    slept.now += 600
    slept.hold(1)
    check(slept.events.contains(.standUpCleared) && slept.last.standUp?.sittingTime ?? 999 < 5, "sleep or long gap resets timer and clears reminder")

    // Quiet during calls pauses sitting time and suppresses reminders.
    let onCall = Session()
    onCall.hold(29 * 60)
    onCall.hold(5 * 60, upright, quiet: "On a call")
    check(reminders(in: onCall.events).isEmpty, "stays quiet and pauses during calls")
    onCall.hold(70)
    check(reminders(in: onCall.events).count == 1, "resumes after the call ends")

    // Acknowledging a break resets the timer for a fresh interval.
    let ack = Session()
    ack.hold(30 * 60 + 5)
    check(reminders(in: ack.events).count == 1, "fires before break acknowledgement")
    ack.engine.acknowledgeStandUpBreak()
    ack.hold(29 * 60)
    check(reminders(in: ack.events).count == 1, "acknowledging break resets countdown")
    ack.hold(70)
    check(reminders(in: ack.events).count == 2 && reminders(in: ack.events)[1].minutes == 30, "fires again 30 minutes after acknowledged break")

    // Snoozing delays the next reminder by 10 minutes while keeping total sitting time.
    let snoozed = Session()
    snoozed.hold(30 * 60 + 5)
    snoozed.engine.snoozeStandUpBreak()
    snoozed.hold(9 * 60)
    check(reminders(in: snoozed.events).count == 1, "snooze stays quiet for 10 minutes")
    snoozed.hold(70)
    let afterSnooze = reminders(in: snoozed.events)
    check(afterSnooze.count == 2 && afterSnooze[1].minutes == 40, "snooze reminds again after 10 minutes with total sitting time")

    // Periodic camera check-ins (30 s and 120 s) track sitting time accurately without keeping camera on.
    let periodic = Session()
    let share = checkIns(periodic, 35 * 60, upright)
    check(reminders(in: periodic.events).count == 1 && share < 0.05, "works with 30 s camera check-ins without extra camera time")

    let slow = Session()
    let slowEnd = slow.now + 35 * 60
    while slow.now < slowEnd {
        slow.hold(1.25, upright)
        slow.now += 120
    }
    check(reminders(in: slow.events).count == 1, "works with 2-minute camera check-ins")

    // Consecutive absent check-ins reset the timer.
    let periodicAway = Session()
    _ = checkIns(periodicAway, 20 * 60, upright)
    for _ in 0..<5 { periodicAway.step(.unusable("No face in view")) }
    periodicAway.now += 60
    for _ in 0..<5 { periodicAway.step(.unusable("No face in view")) }
    check(periodicAway.last.standUp?.sittingTime == 0, "consecutive absent check-ins reset timer")

    // Custom interval and disabling.
    let custom = Session()
    custom.engine.config.standUp.interval = 20 * 60
    custom.hold(20 * 60 + 5)
    check(reminders(in: custom.events).count == 1 && reminders(in: custom.events)[0].minutes == 20, "respects custom interval")
    custom.engine.config.standUp.isEnabled = false
    custom.hold(1)
    check(custom.events.contains(.standUpCleared) && custom.last.standUp == nil, "disabling clears active reminder and status")

    let disabled = Session()
    disabled.engine.config.standUp.isEnabled = false
    disabled.hold(40 * 60)
    check(reminders(in: disabled.events).isEmpty, "disabled timer never notifies")
}

print(failures == 0 ? "\nAll passed" : "\n\(failures) failed")
exit(failures == 0 ? 0 : 1)
