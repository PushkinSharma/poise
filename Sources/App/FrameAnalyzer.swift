import CoreGraphics
import Vision

/// What to draw over the camera picture. Points are normalized to the frame with y pointing up.
struct FrameOverlay {
    var faceBox: CGRect?
    var pupils: [CGPoint] = []
    var lips: [CGPoint] = []
    var shoulders: [CGPoint] = []
    /// Every other body part in view, as lines between joints.
    var bones: [(CGPoint, CGPoint)] = []
    var hands: [CGPoint] = []
}

/// Runs Vision on one frame and reduces it to `Features`.
final class FrameAnalyzer {
    private static let minimumFaceConfidence: Float = 0.5
    private static let minimumLandmarkConfidence: Float = 0.6
    private static let minimumShoulderConfidence: Float = 0.4
    private static let minimumScale = 0.03
    private static let lipGapWorthCheckingForHands = 0.06

    // The landmarks request alone reports yaw in 45 degree steps and no pitch,
    // so faces come from the rectangles request, which measures all three angles.
    private let faceRequest = VNDetectFaceRectanglesRequest()
    private let landmarksRequest = VNDetectFaceLandmarksRequest()
    private let bodyRequest = VNDetectHumanBodyPoseRequest()
    private static let bones: [(VNHumanBodyPoseObservation.JointName, VNHumanBodyPoseObservation.JointName)] = [
        (.leftEar, .leftEye), (.leftEye, .nose), (.nose, .rightEye), (.rightEye, .rightEar), (.nose, .neck),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist), (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.neck, .root), (.root, .leftHip), (.root, .rightHip)
    ]

    private let handRequest: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        return request
    }()

    func analyze(_ handler: VNImageRequestHandler, size: CGSize, detailed: Bool = false) throws -> (Frame, FrameOverlay) {
        var overlay = FrameOverlay()

        try handler.perform([faceRequest])
        let faces = (faceRequest.results ?? []).filter { $0.confidence >= Self.minimumFaceConfidence }
        // The person at the desk is the one closest to the camera.
        guard let nearest = faces.max(by: { $0.boundingBox.height < $1.boundingBox.height }) else {
            return (.unusable("No face in view"), overlay)
        }

        overlay.faceBox = nearest.boundingBox
        landmarksRequest.inputFaceObservations = [nearest]
        try handler.perform([landmarksRequest, bodyRequest])

        guard let face = landmarksRequest.results?.first,
              let landmarks = face.landmarks,
              landmarks.confidence >= Self.minimumLandmarkConfidence,
              let first = landmarks.leftPupil?.pointsInImage(imageSize: size).first,
              let second = landmarks.rightPupil?.pointsInImage(imageSize: size).first,
              let lips = landmarks.innerLips?.pointsInImage(imageSize: size), lips.count >= 6 else {
            return (.unusable("Face not clear"), overlay)
        }
        overlay.pupils = [first, second].map { normalize($0, size) }
        overlay.lips = lips.map { normalize($0, size) }

        let (left, right) = first.x < second.x ? (first, second) : (second, first)
        let yaw = nearest.yaw?.doubleValue ?? 0
        let pupilDistance = distance(left, right) / size.height
        let scale = pupilDistance / max(cos(yaw), 0.7)
        guard scale >= Self.minimumScale else { return (.unusable("Too far from the camera"), overlay) }

        let mouthWidth = distance(lips.min { $0.x < $1.x }!, lips.max { $0.x < $1.x }!) / size.height
        // Six inner-lip points: three along the top, then three back along the bottom.
        let lipGap = distance(lips[1], lips[4]) / size.height

        var features = Features(
            eyeX: (left.x + right.x) / 2 / size.height,
            eyeY: (left.y + right.y) / 2 / size.height,
            scale: scale,
            roll: degrees(atan2(right.y - left.y, right.x - left.x)),
            yaw: degrees(yaw),
            pitch: degrees(nearest.pitch?.doubleValue ?? 0),
            lipGap: lipGap / scale,
            mouthWidth: mouthWidth / scale
        )
        if let (shoulders, points, body) = shoulders(below: features, size: size) {
            features.shoulders = shoulders
            overlay.shoulders = points
            if detailed { overlay.bones = bones(of: body) }
        }
        // Hands only matter when the lips look open, so skip the extra model the rest of the time.
        var handNearMouth = false
        if detailed || features.lipGap >= Self.lipGapWorthCheckingForHands {
            try handler.perform([handRequest])
            let hands = handJoints()
            if detailed { overlay.hands = hands }
            handNearMouth = isNear(lips, hands, reach: scale * size.height, size: size)
        }
        return (.face(features, handNearMouth: handNearMouth), overlay)
    }

    private func shoulders(below face: Features, size: CGSize) -> (ShoulderFeatures, [CGPoint], VNHumanBodyPoseObservation)? {
        for body in bodyRequest.results ?? [] {
            guard let a = try? body.recognizedPoint(.leftShoulder), a.confidence >= Self.minimumShoulderConfidence,
                  let b = try? body.recognizedPoint(.rightShoulder), b.confidence >= Self.minimumShoulderConfidence
            else { continue }

            let (left, right) = a.location.x < b.location.x ? (a.location, b.location) : (b.location, a.location)
            let aspect = size.width / size.height
            let dx = (right.x - left.x) * aspect
            let dy = right.y - left.y
            let midX = (left.x + right.x) / 2 * aspect
            let midY = (left.y + right.y) / 2
            let width = hypot(dx, dy)

            // Must plausibly belong to this face, not to somebody in the background.
            guard midY < face.eyeY, width > 2 * face.scale, width < 12 * face.scale,
                  abs(midX - face.eyeX) < 3 * face.scale else { continue }
            return (ShoulderFeatures(midY: midY, width: width, tilt: degrees(atan2(dy, dx))), [left, right], body)
        }
        return nil
    }

    private func bones(of body: VNHumanBodyPoseObservation) -> [(CGPoint, CGPoint)] {
        func point(_ name: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let joint = try? body.recognizedPoint(name), joint.confidence >= 0.3 else { return nil }
            return joint.location
        }
        return Self.bones.compactMap { from, to in
            guard let a = point(from), let b = point(to) else { return nil }
            return (a, b)
        }
    }

    private func handJoints() -> [CGPoint] {
        (handRequest.results ?? []).flatMap { hand in
            ((try? hand.recognizedPoints(.all))?.values.filter { $0.confidence >= 0.4 } ?? []).map(\.location)
        }
    }

    private func isNear(_ lips: [CGPoint], _ joints: [CGPoint], reach: Double, size: CGSize) -> Bool {
        let mouth = CGPoint(
            x: lips.map(\.x).reduce(0, +) / Double(lips.count),
            y: lips.map(\.y).reduce(0, +) / Double(lips.count)
        )
        return joints.contains {
            distance(CGPoint(x: $0.x * size.width, y: $0.y * size.height), mouth) < reach * 1.2
        }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }
    private func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
    private func normalize(_ point: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: point.x / size.width, y: point.y / size.height)
    }
}
