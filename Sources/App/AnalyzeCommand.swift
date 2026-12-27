import AppKit
import Vision

/// `FaceMonitor --analyze a.jpg b.jpg` scores photos against the first one, for tuning without a camera.
enum AnalyzeCommand {
    static func run(_ paths: [String]) {
        let analyzer = FrameAnalyzer()
        var baseline: Features?

        for path in paths {
            print((path as NSString).lastPathComponent)
            guard let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let (frame, _) = try? analyzer.analyze(
                      VNImageRequestHandler(cgImage: image), size: CGSize(width: image.width, height: image.height)
                  ) else {
                print("  could not be read")
                continue
            }
            guard case .face(let features, let handNearMouth) = frame else {
                if case .unusable(let reason) = frame { print("  \(reason)") }
                continue
            }
            print(String(
                format: "  eyeY %.3f  scale %.4f  roll %.1f  yaw %.1f  pitch %.1f  lipGap %.3f  mouthWidth %.2f  hand %@",
                features.eyeY, features.scale, features.roll, features.yaw, features.pitch,
                features.lipGap, features.mouthWidth, handNearMouth ? "yes" : "no"
            ))
            if let s = features.shoulders {
                print(String(format: "  shoulders midY %.3f  width %.3f  tilt %.1f", s.midY, s.width, s.tilt))
            }
            let reference = baseline ?? features
            baseline = reference
            let scorer = PostureScorer(baseline: Baseline(features: reference, lidAngle: nil), lidAngle: nil)
            for habit in Habit.allCases where habit.needsCalibration {
                switch scorer.reading(for: habit, features, tolerance: 1) {
                case .score(let score, let detail): print(String(format: "  %@ %.2f", habit.title, score), detail ?? "")
                case .notCounted(let reason): print("  \(habit.title): \(reason)")
                }
            }
        }
    }
}
