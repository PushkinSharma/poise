import Foundation
import Vision

struct MouthDetectionSnapshot {
    let face: VNFaceObservation?
    let mouthLandmark: VNFaceLandmarkRegion2D?
    let outerMouthLandmark: VNFaceLandmarkRegion2D?
    let usesInnerLips: Bool
    let score: Double
    let innerScore: Double?
    let outerScore: Double?
    let faceConfidence: Float
    let sensitivity: Double
    let alertDelay: Double
    let isReliable: Bool
    let ignoredReason: String?
    let isAboveThreshold: Bool
    let openDuration: TimeInterval
    let wouldAlert: Bool
    let measureRect: CGRect?
}

enum PostureIssue: String, CaseIterable {
    case forwardHead = "Forward head"
    case raisedShoulders = "Raised shoulders"
    case unevenShoulders = "Uneven shoulders"
    case roundedShoulders = "Rounded shoulders"

    var alertTitle: String {
        switch self {
        case .forwardHead: return "Slouching / forward head"
        case .raisedShoulders: return "Tensed shoulders"
        case .unevenShoulders: return "Uneven shoulders"
        case .roundedShoulders: return "Rounded shoulders"
        }
    }

    var alertBody: String {
        switch self {
        case .forwardHead: return "Sit tall — ears over shoulders, chin gently tucked."
        case .raisedShoulders: return "Drop your shoulders away from your ears and relax."
        case .unevenShoulders: return "Level your shoulders — one side is riding higher."
        case .roundedShoulders: return "Open your chest — roll shoulders back and down."
        }
    }
}

struct PostureJointPoint {
    let name: VNHumanBodyPoseObservation.JointName
    let location: CGPoint
    let confidence: Float
}

struct PostureBaseline: Codable, Equatable {
    /// Nose X relative to shoulder midpoint (Vision normalized space).
    var noseForwardOffset: Double
    /// Average shoulder Y minus neck Y (shoulders below neck → negative-ish; raised → closer to 0).
    var shoulderElevation: Double
    /// Absolute left/right shoulder Y difference.
    var shoulderAsymmetry: Double
    /// Distance between left and right shoulders.
    var shoulderWidth: Double
    /// Face pitch in radians when available (negative often = looking down / forward).
    var facePitch: Double?
}

struct PostureDetectionSnapshot {
    let joints: [PostureJointPoint]
    let face: VNFaceObservation?
    let baseline: PostureBaseline?
    let noseForwardOffset: Double?
    let shoulderElevation: Double?
    let shoulderAsymmetry: Double?
    let shoulderWidth: Double?
    let facePitch: Double?
    /// How far each metric exceeds its threshold (0 = fine).
    let forwardHeadScore: Double
    let raisedShouldersScore: Double
    let unevenShouldersScore: Double
    let roundedShouldersScore: Double
    let activeIssues: [PostureIssue]
    let sensitivity: Double
    let alertDelay: Double
    let isReliable: Bool
    let ignoredReason: String?
    let isAboveThreshold: Bool
    let badDuration: TimeInterval
    let wouldAlert: Bool
    let isCalibrated: Bool
}

struct HabitPreviewSnapshot {
    let mouth: MouthDetectionSnapshot?
    let posture: PostureDetectionSnapshot?
}

enum MonitorError: LocalizedError {
    case noCamera
    case cannotAddCamera
    case cannotAddOutput

    var errorDescription: String? {
        switch self {
        case .noCamera:
            return "No camera was found."
        case .cannotAddCamera:
            return "The camera could not be added to the capture session."
        case .cannotAddOutput:
            return "The video output could not be added to the capture session."
        }
    }
}

extension Double {
    func nonZero(or fallback: Double) -> Double {
        self == 0 ? fallback : self
    }

    func clamped(to range: ClosedRange<Double>) -> Double {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
