import Foundation

/// A posture as its difference from the calibrated one, so it still means the same after recalibrating.
/// Distances are in pupil distances, angles in degrees.
struct PostureSignature: Codable, Equatable {
    var drop: Double
    var approach: Double
    var pitch: Double
    var yaw: Double
    var roll: Double
    var shoulderTilt: Double?
    var neckShortening: Double?

    /// How different two postures are. Around 1 is a difference that would matter on its own.
    func distance(to other: PostureSignature) -> Double {
        var parts = [
            (drop - other.drop) / PostureScorer.dropTolerance,
            (approach - other.approach) / PostureScorer.forwardTolerance,
            (pitch - other.pitch) / 12,
            (yaw - other.yaw) / 12,
            (roll - other.roll) / PostureScorer.headTiltTolerance
        ]
        if let a = shoulderTilt, let b = other.shoulderTilt { parts.append((a - b) / PostureScorer.shoulderTiltTolerance) }
        if let a = neckShortening, let b = other.neckShortening { parts.append((a - b) / PostureScorer.shoulderRaiseTolerance) }
        return parts.map { $0 * $0 }.reduce(0, +).squareRoot()
    }
}

enum Verdict: Codable, Equatable {
    case good
    case bad(Habit)
}

struct PostureExample: Codable, Equatable, Identifiable {
    var id = UUID()
    var signature: PostureSignature
    var cameraID: String
    var capturedAt: Date
    /// What the app thought before being told.
    var guess: Verdict
    /// What the user said. Unanswered examples don't affect anything.
    var verdict: Verdict?
}

enum PostureLibrary {
    static let matchRadius = 0.8

    /// The user's verdict on the closest example, unless a calibrated posture is closer still.
    static func match(
        _ now: PostureSignature, examples: [PostureExample], calibrated: [PostureSignature]
    ) -> Verdict? {
        let nearest = examples.filter { $0.verdict != nil }
            .map { (verdict: $0.verdict, distance: now.distance(to: $0.signature)) }
            .min { $0.distance < $1.distance }
        guard let nearest, nearest.distance <= matchRadius,
              calibrated.allSatisfy({ now.distance(to: $0) > nearest.distance }) else { return nil }
        return nearest.verdict
    }

    /// Lets the user's verdict overrule the measured scores.
    static func apply(_ verdict: Verdict, to readings: inout [Habit: Reading]) {
        switch verdict {
        case .good:
            for habit in Habit.allCases where habit.needsCalibration {
                if case .score(let score, _)? = readings[habit] {
                    readings[habit] = .score(min(score, 0.5), detail: nil)
                }
            }
        case .bad(let habit):
            var score = 1.3
            if case .score(let measured, _)? = readings[habit] { score = max(score, measured) }
            readings[habit] = .score(score, detail: nil)
        }
    }

    static func guess(from readings: [Habit: Reading]) -> Verdict {
        let scores = Habit.allCases.filter(\.needsCalibration).compactMap { habit -> (habit: Habit, score: Double)? in
            guard case .score(let score, _)? = readings[habit] else { return nil }
            return (habit, score)
        }
        guard let worst = scores.max(by: { $0.score < $1.score }), worst.score >= 1 else { return .good }
        return .bad(worst.habit)
    }
}

/// Notices postures the user keeps coming back to that nobody has judged yet.
struct PostureCollector {
    static let sameRadius = 0.6
    static let steadyFrames = 3
    /// Visits are counted at most once a minute, so four of them mean a real habit.
    static let visitSpacing: TimeInterval = 60
    static let requiredVisits = 4
    private static let capacity = 30

    private struct Candidate {
        var signature: PostureSignature
        var visits = 0
        var lastVisit = -TimeInterval.infinity
        var steadyFrames = 0
    }

    private var candidates: [Candidate] = []

    /// Returns true when the current posture has earned a photo.
    mutating func observe(_ now: PostureSignature, known: [PostureSignature], time: TimeInterval) -> Bool {
        let nearest = candidates.indices.min {
            now.distance(to: candidates[$0].signature) < now.distance(to: candidates[$1].signature)
        }.flatMap { now.distance(to: candidates[$0].signature) <= Self.sameRadius ? $0 : nil }
        for index in candidates.indices where index != nearest { candidates[index].steadyFrames = 0 }

        if known.contains(where: { now.distance(to: $0) <= PostureLibrary.matchRadius }) {
            if let nearest { candidates.remove(at: nearest) }
            return false
        }
        guard let index = nearest else {
            if candidates.count >= Self.capacity,
               let stalest = candidates.indices.min(by: { candidates[$0].lastVisit < candidates[$1].lastVisit }) {
                candidates.remove(at: stalest)
            }
            candidates.append(Candidate(signature: now, steadyFrames: 1))
            return false
        }
        candidates[index].steadyFrames += 1
        guard candidates[index].steadyFrames >= Self.steadyFrames,
              time - candidates[index].lastVisit >= Self.visitSpacing else { return false }
        candidates[index].lastVisit = time
        candidates[index].visits += 1
        guard candidates[index].visits >= Self.requiredVisits else { return false }
        candidates.remove(at: index)
        return true
    }
}
