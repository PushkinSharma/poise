import Foundation

enum Reading: Equatable {
    /// 1.0 is the alert threshold.
    case score(Double, detail: String?)
    case notCounted(String)
}

/// Compares a face-and-shoulders reading with the calibrated baseline.
///
/// Distances are converted to "pupil distances" (about 6.3 cm), so tolerances mean the same thing
/// whatever the seating distance.
struct PostureScorer {
    static let maxLidChange = 8.0

    /// Tolerances in pupil distances or degrees, at balanced strictness.
    static let dropTolerance = 0.65
    static let forwardTolerance = 1.3
    static let shoulderTiltTolerance = 9.0
    static let headTiltTolerance = 14.0
    static let shoulderRaiseTolerance = 0.65

    /// Screens whose head angles differ by less than this from the closest match are all considered.
    static let screenAmbiguity = 5.0

    let baseline: Baseline
    let lidAngle: Double?

    /// Looking down at a laptop lowers and tips the head without any slouching, so each reading is
    /// compared with the good posture for the screen the head points at. In between, the more
    /// forgiving screen wins.
    static func reading(
        for habit: Habit, _ now: Features, screens: [Baseline], lidAngle: Double?, tolerance: Double
    ) -> Reading {
        let turns = screens.map { headTurn(now, from: $0.features) }
        let closest = turns.min() ?? 0
        let readings = zip(screens, turns).filter { $0.1 <= closest + screenAmbiguity }.map {
            PostureScorer(baseline: $0.0, lidAngle: lidAngle).reading(for: habit, now, tolerance: tolerance)
        }
        let scored = readings.compactMap { reading -> (score: Double, reading: Reading)? in
            guard case .score(let score, _) = reading else { return nil }
            return (score, reading)
        }
        return scored.min { $0.score < $1.score }?.reading ?? readings.first ?? .notCounted("Calibrate first")
    }

    static func nearestScreen(_ now: Features, in screens: [Baseline]) -> Int? {
        screens.indices.min { headTurn(now, from: screens[$0].features) < headTurn(now, from: screens[$1].features) }
    }

    private static func headTurn(_ now: Features, from base: Features) -> Double {
        hypot(now.pitch - base.pitch, now.yaw - base.yaw)
    }

    private var base: Features { baseline.features }

    private var lidChange: Double {
        guard let lidAngle, let calibrated = baseline.lidAngle else { return 0 }
        return lidAngle - calibrated
    }

    var screenMovedTooFar: Bool { abs(lidChange) > Self.maxLidChange }

    /// Reasons the pose says nothing about posture, such as glancing at a second screen.
    func skipReason(_ now: Features) -> String? {
        if screenMovedTooFar { return "Screen angle changed, recalibrate" }
        if abs(now.yaw - base.yaw) > 20 { return "Looking away" }
        if abs(now.pitch - base.pitch) > 20 { return "Looking up or down" }
        return nil
    }

    func reading(for habit: Habit, _ now: Features, tolerance: Double) -> Reading {
        if let reason = skipReason(now) { return .notCounted(reason) }
        switch habit {
        case .slouching:
            return .score(headDrop(now) / (Self.dropTolerance * tolerance), detail: nil)
        case .headForward:
            return .score(forwardScore(now) / tolerance, detail: nil)
        case .shoulders:
            return shoulderReading(now, tolerance: tolerance)
        case .mouthOpen:
            return .notCounted("Not a posture habit")
        }
    }

    /// The posture relative to this baseline, or nil when the screen moved too far to compare.
    func signature(of now: Features) -> PostureSignature? {
        guard !screenMovedTooFar else { return nil }
        var signature = PostureSignature(
            drop: rawDrop(now),
            approach: approach(from: base.scale, to: now.scale),
            pitch: now.pitch - base.pitch, yaw: now.yaw - base.yaw, roll: now.roll - base.roll
        )
        if let before = base.shoulders, let after = now.shoulders {
            signature.shoulderTilt = after.tilt - before.tilt
            signature.neckShortening = (base.eyeY - before.midY) / base.scale - (now.eyeY - after.midY) / now.scale
        }
        return signature
    }

    private func rawDrop(_ now: Features) -> Double {
        (expectedY(base.eyeY) - 0.5) / base.scale - (now.eyeY - 0.5) / now.scale
    }

    /// How far the head sank, in pupil distances.
    private func headDrop(_ now: Features) -> Double {
        // The camera looks slightly upwards, so reclining alone makes the head appear lower.
        let recline = max(0, -approach(from: base.scale, to: now.scale)) * 0.35
        // Rounding in the lid sensor and an approximate lens model make corrections less certain.
        let lidUncertainty = abs(lidChange) * 0.05
        return max(0, rawDrop(now) - recline - lidUncertainty)
    }

    private func forwardScore(_ now: Features) -> Double {
        let head = approach(from: base.scale, to: now.scale)
        guard head > 0 else { return 0 }
        var tolerance = Self.forwardTolerance
        if let before = base.shoulders, let after = now.shoulders {
            // Shoulders came along with the head: a chair pulled in, not a jutting neck.
            // Growing is trusted, shrinking is not, because turning the torso also narrows shoulders.
            let shoulderGrowth = after.width / before.width - 1
            let headGrowth = now.scale / base.scale - 1
            if headGrowth > 0, shoulderGrowth > 0.6 * headGrowth { tolerance *= 1.8 }
        }
        return head / tolerance
    }

    private func shoulderReading(_ now: Features, tolerance: Double) -> Reading {
        let headTilt = angleDifference(now.roll, base.roll) / Self.headTiltTolerance
        guard let before = base.shoulders, let after = now.shoulders else {
            return .score(headTilt / tolerance, detail: "Leaning to one side")
        }
        let tilt = max(headTilt, angleDifference(after.tilt, before.tilt) / Self.shoulderTiltTolerance)

        // A shorter neck means raised shoulders only while the head stays where it was.
        var raise = 0.0
        let headMoved = headDrop(now) > 0.4 || abs(approach(from: base.scale, to: now.scale)) > 1.0
        if !headMoved {
            let neckBefore = (base.eyeY - before.midY) / base.scale
            let neckNow = (now.eyeY - after.midY) / now.scale
            raise = max(0, neckBefore - neckNow) / Self.shoulderRaiseTolerance
        }
        return .score(
            max(tilt, raise) / tolerance,
            detail: raise > tilt ? "Shoulders raised" : "Leaning to one side"
        )
    }

    /// How much nearer the camera something is, in pupil distances.
    private func approach(from before: Double, to after: Double) -> Double {
        baseline.focalLength * (1 / before - 1 / after)
    }

    /// Where a calibrated height should appear now that the screen has been tilted.
    private func expectedY(_ y: Double) -> Double {
        let angle = atan((y - 0.5) / baseline.focalLength) - lidChange * .pi / 180
        return 0.5 + baseline.focalLength * tan(angle)
    }

    private func angleDifference(_ a: Double, _ b: Double) -> Double {
        abs((a - b).remainder(dividingBy: 360))
    }
}
