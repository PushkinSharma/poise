import Foundation

struct Baseline: Codable, Equatable {
    var features: Features
    var lidAngle: Double?
    /// Focal length in frame heights. Depends on the shape of the picture.
    var focalLength = 1.27
}

/// Collects a few seconds of steady good posture and refuses to save a shaky or skewed baseline.
struct Calibrator {
    enum Progress: Equatable {
        case collecting(Double, hint: String?)
        case finished(Baseline)
        case failed(String)
    }

    static let settleTime: TimeInterval = 3
    static let requiredSamples = 32
    static let timeout: TimeInterval = 25

    private let startedAt: TimeInterval
    private var samples: [Features] = []

    init(now: TimeInterval) { startedAt = now }

    mutating func add(_ frame: Frame, lidAngle: Double?, focalLength: Double, now: TimeInterval) -> Progress {
        let elapsed = now - startedAt
        if elapsed < Self.settleTime {
            return .collecting(0, hint: "Get comfortable: starting in \(Int((Self.settleTime - elapsed).rounded(.up)))…")
        }
        let hint = accept(frame)
        if samples.count >= Self.requiredSamples, let median = Features.median(of: samples) {
            return .finished(Baseline(features: median, lidAngle: lidAngle, focalLength: focalLength))
        }
        if elapsed > Self.timeout {
            return .failed(hint ?? "Couldn't get a steady reading. Try again in better light.")
        }
        return .collecting(Double(samples.count) / Double(Self.requiredSamples), hint: hint)
    }

    private mutating func accept(_ frame: Frame) -> String? {
        switch frame {
        case .unusable(let reason):
            return reason
        case .face(let features, let handNearMouth):
            if handNearMouth { return "Move your hand away from your face" }
            if abs(features.yaw) > 25 { return "Face the screen" }
            if abs(features.roll) > 12 { return "Keep your head level" }
            if features.lipGap > 0.11 { return "Close your lips gently" }

            if let current = Features.median(of: samples),
               abs(current.eyeY - features.eyeY) > 0.25 * current.scale
                || abs(features.scale / current.scale - 1) > 0.08 {
                samples = []
                return "Hold still for a moment"
            }
            samples.append(features)
            return nil
        }
    }
}
