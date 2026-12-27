import Foundation

/// Tells a resting open mouth apart from speech, smiles and hands near the face.
struct MouthScorer {
    static let gapTolerance = 0.09
    static let defaultClosedGap = 0.04
    static let speechWindow: TimeInterval = 4
    static let speechVariation = 0.03

    private var history: [(time: TimeInterval, gap: Double)] = []

    mutating func reading(
        raw: Features,
        smoothed: Features,
        handNearMouth: Bool,
        baseline: Features?,
        tolerance: Double,
        now: TimeInterval
    ) -> Reading {
        if handNearMouth {
            history = []
            return .notCounted("Hand near mouth")
        }
        if abs(raw.yaw) > 30 { return .notCounted("Looking away") }
        if abs(raw.pitch - (baseline?.pitch ?? raw.pitch)) > 25 { return .notCounted("Looking up or down") }

        history.append((now, raw.lipGap))
        history.removeAll { now - $0.time > Self.speechWindow }
        if history.map(\.gap).standardDeviation > Self.speechVariation {
            return .score(0, detail: "Talking or moving")
        }
        if let baseline, smoothed.mouthWidth > baseline.mouthWidth * 1.15 {
            return .score(0, detail: "Smiling")
        }
        let closed = baseline?.lipGap ?? Self.defaultClosedGap
        return .score(max(0, smoothed.lipGap - closed) / (Self.gapTolerance * tolerance), detail: nil)
    }

    mutating func reset() { history = [] }
}
