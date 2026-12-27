import CoreGraphics
import Foundation

/// Lengths are in frame heights with y pointing up, so horizontal and vertical distances are comparable.
/// Angles are in degrees.
struct ShoulderFeatures: Codable, Equatable {
    var midY: Double
    var width: Double
    var tilt: Double
}

struct Features: Codable, Equatable {
    var eyeX: Double
    var eyeY: Double
    /// Distance between the pupils, corrected for head yaw. The ruler for everything else.
    var scale: Double
    var roll: Double
    var yaw: Double
    var pitch: Double
    /// Gap between the inner lips and mouth width, both relative to `scale`.
    var lipGap: Double
    var mouthWidth: Double
    var shoulders: ShoulderFeatures?

    static func median(of samples: [Features]) -> Features? {
        guard !samples.isEmpty else { return nil }
        func mid(_ key: KeyPath<Features, Double>) -> Double { samples.map { $0[keyPath: key] }.median }

        let bodies = samples.compactMap(\.shoulders)
        let shoulders: ShoulderFeatures? = bodies.count * 2 > samples.count
            ? ShoulderFeatures(
                midY: bodies.map(\.midY).median,
                width: bodies.map(\.width).median,
                tilt: bodies.map(\.tilt).median
            )
            : nil

        return Features(
            eyeX: mid(\.eyeX), eyeY: mid(\.eyeY), scale: mid(\.scale),
            roll: mid(\.roll), yaw: mid(\.yaw), pitch: mid(\.pitch),
            lipGap: mid(\.lipGap), mouthWidth: mid(\.mouthWidth),
            shoulders: shoulders
        )
    }
}

enum Frame {
    case face(Features, handNearMouth: Bool)
    case unusable(String)
}

extension Array where Element == Double {
    var median: Double {
        let sorted = self.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    var standardDeviation: Double {
        guard count > 1 else { return 0 }
        let mean = reduce(0, +) / Double(count)
        return (map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(count)).squareRoot()
    }
}
