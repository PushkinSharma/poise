import AVFoundation
import Foundation
import UserNotifications
import Vision

final class HabitMonitor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onStateChange: (() -> Void)?
    var onPreviewUpdate: ((HabitPreviewSnapshot) -> Void)?
    var previewEnabled = false
    var frameSize = CGSize(width: 4, height: 3)
    var captureSession: AVCaptureSession { session }

    // MARK: - Feature toggles

    var mouthEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Keys.mouthEnabled) == nil { return true }
            return UserDefaults.standard.bool(forKey: Keys.mouthEnabled)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.mouthEnabled)
            onStateChange?()
        }
    }

    var postureEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Keys.postureEnabled) == nil { return true }
            return UserDefaults.standard.bool(forKey: Keys.postureEnabled)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.postureEnabled)
            onStateChange?()
        }
    }

    // MARK: - Mouth settings

    var mouthSensitivity: Double {
        get { UserDefaults.standard.double(forKey: Keys.mouthSensitivity).nonZero(or: 0.22) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.mouthSensitivity) }
    }

    var mouthAlertDelay: Double {
        get { UserDefaults.standard.double(forKey: Keys.mouthAlertDelay).nonZero(or: 3.0) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.mouthAlertDelay) }
    }

    // MARK: - Posture settings

    var postureSensitivity: Double {
        get { UserDefaults.standard.double(forKey: Keys.postureSensitivity).nonZero(or: 0.55) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.postureSensitivity) }
    }

    var postureAlertDelay: Double {
        get { UserDefaults.standard.double(forKey: Keys.postureAlertDelay).nonZero(or: 8.0) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.postureAlertDelay) }
    }

    var postureBaseline: PostureBaseline? {
        get {
            guard let data = UserDefaults.standard.data(forKey: Keys.postureBaseline) else { return nil }
            return try? JSONDecoder().decode(PostureBaseline.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: Keys.postureBaseline)
            } else {
                UserDefaults.standard.removeObject(forKey: Keys.postureBaseline)
            }
            onStateChange?()
        }
    }

    var isCalibrated: Bool { postureBaseline != nil }

    private(set) var isRunning = false

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let videoQueue = DispatchQueue(label: "local.pushkin.HabitMonitor.video")
    private let visionQueue = DispatchQueue(label: "local.pushkin.HabitMonitor.vision")
    private var lastProcessedAt = Date.distantPast
    private var isConfigured = false

    // Mouth state
    private var mouthOpenedAt: Date?
    private var lastMouthAlertAt = Date.distantPast

    // Posture state
    private var postureBadAt: Date?
    private var lastPostureAlertAt = Date.distantPast
    private var pendingCalibrationSamples: [PostureBaseline] = []
    private var isCalibrating = false
    private var latestMetricsForCalibration: PostureMetrics?

    // Smoothed posture metrics (EMA)
    private var smoothedMetrics: PostureMetrics?

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startAuthorized()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard granted else { return }
                self?.startAuthorized()
            }
        default:
            Notifier.shared.send(
                title: "Camera permission needed",
                body: "Enable camera access for Habit Monitor in System Settings."
            )
        }
    }

    func stop() {
        guard isRunning else { return }
        session.stopRunning()
        isRunning = false
        mouthOpenedAt = nil
        postureBadAt = nil
        isCalibrating = false
        pendingCalibrationSamples.removeAll()
        onStateChange?()
    }

    /// Sit tall and relaxed, then call this. Collects ~2s of samples and stores the average baseline.
    func beginCalibration() {
        guard isRunning else {
            start()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.beginCalibration()
            }
            return
        }
        isCalibrating = true
        pendingCalibrationSamples.removeAll()
        Notifier.shared.send(
            title: "Calibrating posture",
            body: "Sit tall with relaxed shoulders for about 2 seconds…"
        )
    }

    func clearCalibration() {
        postureBaseline = nil
        smoothedMetrics = nil
    }

    // MARK: - Session

    private func startAuthorized() {
        videoQueue.async {
            do {
                if !self.isConfigured {
                    try self.configureSession()
                    self.isConfigured = true
                }
                if !self.session.isRunning {
                    self.session.startRunning()
                }
                DispatchQueue.main.async {
                    self.isRunning = true
                    self.onStateChange?()
                }
            } catch {
                Notifier.shared.send(title: "Habit Monitor could not start", body: error.localizedDescription)
            }
        }
    }

    private func configureSession() throws {
        session.beginConfiguration()
        // Medium gives body-pose joints more pixels than .low without heavy CPU cost.
        session.sessionPreset = .medium

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified) else {
            throw MonitorError.noCamera
        }

        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw MonitorError.cannotAddCamera }
        session.addInput(input)

        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: visionQueue)
        guard session.canAddOutput(output) else { throw MonitorError.cannotAddOutput }
        session.addOutput(output)

        let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        frameSize = CGSize(width: Int(dimensions.width), height: Int(dimensions.height))

        session.commitConfiguration()
    }

    private var captureOrientation: CGImagePropertyOrientation {
        guard let connection = output.connection(with: .video) else { return .up }
        switch connection.videoRotationAngle {
        case 90: return .left
        case 180: return .down
        case 270: return .right
        default: return .up
        }
    }

    // MARK: - Frame processing

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let now = Date()
        guard now.timeIntervalSince(lastProcessedAt) >= 0.35 else { return }
        lastProcessedAt = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        var requests: [VNRequest] = []
        var faceRequest: VNDetectFaceLandmarksRequest?
        var bodyRequest: VNDetectHumanBodyPoseRequest?

        if mouthEnabled || postureEnabled {
            let face = VNDetectFaceLandmarksRequest()
            faceRequest = face
            requests.append(face)
        }

        if postureEnabled {
            let body = VNDetectHumanBodyPoseRequest()
            bodyRequest = body
            requests.append(body)
        }

        guard !requests.isEmpty else { return }

        let handler = VNImageRequestHandler(
            cvPixelBuffer: pixelBuffer,
            orientation: captureOrientation,
            options: [:]
        )

        do {
            try handler.perform(requests)
        } catch {
            return
        }

        let face = (faceRequest?.results as? [VNFaceObservation])?.first
        let body = (bodyRequest?.results as? [VNHumanBodyPoseObservation])?.first

        let mouthSnapshot = mouthEnabled
            ? processMouth(face: face, at: now)
            : nil

        let postureSnapshot = postureEnabled
            ? processPosture(body: body, face: face, at: now)
            : nil

        publishPreview(mouth: mouthSnapshot, posture: postureSnapshot)
    }

    // MARK: - Mouth

    private struct MouthEvaluation {
        let score: Double
        let innerScore: Double?
        let outerScore: Double?
        let mouth: VNFaceLandmarkRegion2D
        let outerMouth: VNFaceLandmarkRegion2D?
        let usesInnerLips: Bool
        let measureRect: CGRect?
        let faceConfidence: Float
        let isReliable: Bool
        let ignoredReason: String?
        let isAboveThreshold: Bool
    }

    private func processMouth(face: VNFaceObservation?, at date: Date) -> MouthDetectionSnapshot {
        let innerLips = face?.landmarks?.innerLips
        let outerLips = face?.landmarks?.outerLips

        guard let face, let evaluation = evaluateMouth(face: face, innerLips: innerLips, outerLips: outerLips) else {
            mouthOpenedAt = nil
            return MouthDetectionSnapshot(
                face: face,
                mouthLandmark: nil,
                outerMouthLandmark: nil,
                usesInnerLips: false,
                score: 0,
                innerScore: nil,
                outerScore: nil,
                faceConfidence: face?.confidence ?? 0,
                sensitivity: mouthSensitivity,
                alertDelay: mouthAlertDelay,
                isReliable: false,
                ignoredReason: face == nil ? "No face detected" : "No mouth landmarks detected",
                isAboveThreshold: false,
                openDuration: 0,
                wouldAlert: false,
                measureRect: nil
            )
        }

        var openDuration: TimeInterval = 0
        var wouldAlert = false

        if evaluation.isAboveThreshold {
            if mouthOpenedAt == nil {
                mouthOpenedAt = date
            }
            openDuration = date.timeIntervalSince(mouthOpenedAt ?? date)
            let sinceLastAlert = date.timeIntervalSince(lastMouthAlertAt)
            wouldAlert = openDuration >= mouthAlertDelay && sinceLastAlert >= 20
            if wouldAlert {
                lastMouthAlertAt = date
                Notifier.shared.send(
                    title: "Mouth open",
                    body: "Close your mouth and breathe through your nose."
                )
            }
        } else {
            mouthOpenedAt = nil
        }

        return MouthDetectionSnapshot(
            face: face,
            mouthLandmark: evaluation.mouth,
            outerMouthLandmark: evaluation.outerMouth,
            usesInnerLips: evaluation.usesInnerLips,
            score: evaluation.score,
            innerScore: evaluation.innerScore,
            outerScore: evaluation.outerScore,
            faceConfidence: evaluation.faceConfidence,
            sensitivity: mouthSensitivity,
            alertDelay: mouthAlertDelay,
            isReliable: evaluation.isReliable,
            ignoredReason: evaluation.ignoredReason,
            isAboveThreshold: evaluation.isAboveThreshold,
            openDuration: openDuration,
            wouldAlert: wouldAlert,
            measureRect: evaluation.measureRect
        )
    }

    private func evaluateMouth(
        face: VNFaceObservation,
        innerLips: VNFaceLandmarkRegion2D?,
        outerLips: VNFaceLandmarkRegion2D?
    ) -> MouthEvaluation? {
        guard let mouth = innerLips ?? outerLips else { return nil }

        let innerScore = innerLips.map { mouthOpenScore(from: $0) }
        let outerScore = outerLips.map { mouthOpenScore(from: $0) }
        let score = innerScore ?? outerScore ?? 0
        var ignoredReason: String?

        if face.confidence < 0.65 {
            ignoredReason = "Low face confidence — face may be partially blocked"
        } else if let innerScore, let outerScore {
            if abs(innerScore - outerScore) > 0.12 {
                ignoredReason = "Inner/outer lips disagree — common with hand or object near mouth"
            } else if innerScore >= mouthSensitivity && outerScore < mouthSensitivity * 0.8 {
                ignoredReason = "Inner lips look open but outer lips look closed — likely landmark error"
            }
        }

        let isReliable = ignoredReason == nil
        return MouthEvaluation(
            score: score,
            innerScore: innerScore,
            outerScore: outerScore,
            mouth: mouth,
            outerMouth: outerLips,
            usesInnerLips: innerLips != nil,
            measureRect: mouthMeasureRect(for: mouth, face: face),
            faceConfidence: face.confidence,
            isReliable: isReliable,
            ignoredReason: ignoredReason,
            isAboveThreshold: isReliable && score >= mouthSensitivity
        )
    }

    private func mouthMeasureRect(for mouth: VNFaceLandmarkRegion2D, face: VNFaceObservation?) -> CGRect? {
        guard let face else { return nil }
        let points = mouth.normalizedPoints
        guard points.count >= 4 else { return nil }

        let minX = points.map(\.x).min() ?? 0
        let maxX = points.map(\.x).max() ?? 0
        let minY = points.map(\.y).min() ?? 0
        let maxY = points.map(\.y).max() ?? 0
        let box = face.boundingBox

        return CGRect(
            x: box.origin.x + minX * box.width,
            y: box.origin.y + minY * box.height,
            width: (maxX - minX) * box.width,
            height: (maxY - minY) * box.height
        )
    }

    private func mouthOpenScore(from mouth: VNFaceLandmarkRegion2D) -> Double {
        let points = mouth.normalizedPoints
        guard points.count >= 4 else { return 0 }

        let minX = points.map(\.x).min() ?? 0
        let maxX = points.map(\.x).max() ?? 0
        let minY = points.map(\.y).min() ?? 0
        let maxY = points.map(\.y).max() ?? 0
        let width = max(Double(maxX - minX), 0.001)
        let height = Double(maxY - minY)
        return height / width
    }

    // MARK: - Posture

    private struct PostureMetrics {
        var noseForwardOffset: Double
        var shoulderElevation: Double
        var shoulderAsymmetry: Double
        var shoulderWidth: Double
        var facePitch: Double?
        var joints: [PostureJointPoint]
    }

    private func processPosture(
        body: VNHumanBodyPoseObservation?,
        face: VNFaceObservation?,
        at date: Date
    ) -> PostureDetectionSnapshot {
        let baseline = postureBaseline

        guard let body, let metrics = extractMetrics(from: body, face: face) else {
            postureBadAt = nil
            return PostureDetectionSnapshot(
                joints: [],
                face: face,
                baseline: baseline,
                noseForwardOffset: nil,
                shoulderElevation: nil,
                shoulderAsymmetry: nil,
                shoulderWidth: nil,
                facePitch: face?.pitch?.doubleValue,
                forwardHeadScore: 0,
                raisedShouldersScore: 0,
                unevenShouldersScore: 0,
                roundedShouldersScore: 0,
                activeIssues: [],
                sensitivity: postureSensitivity,
                alertDelay: postureAlertDelay,
                isReliable: false,
                ignoredReason: body == nil
                    ? "No upper body detected — sit farther back so shoulders are visible"
                    : "Shoulders/neck not confident enough",
                isAboveThreshold: false,
                badDuration: 0,
                wouldAlert: false,
                isCalibrated: baseline != nil
            )
        }

        latestMetricsForCalibration = metrics
        let smoothed = smooth(metrics)
        smoothedMetrics = smoothed

        if isCalibrating {
            handleCalibrationSample(smoothed)
        }

        guard let baseline else {
            postureBadAt = nil
            return PostureDetectionSnapshot(
                joints: smoothed.joints,
                face: face,
                baseline: nil,
                noseForwardOffset: smoothed.noseForwardOffset,
                shoulderElevation: smoothed.shoulderElevation,
                shoulderAsymmetry: smoothed.shoulderAsymmetry,
                shoulderWidth: smoothed.shoulderWidth,
                facePitch: smoothed.facePitch,
                forwardHeadScore: 0,
                raisedShouldersScore: 0,
                unevenShouldersScore: 0,
                roundedShouldersScore: 0,
                activeIssues: [],
                sensitivity: postureSensitivity,
                alertDelay: postureAlertDelay,
                isReliable: true,
                ignoredReason: "Not calibrated — sit tall and use Calibrate Posture",
                isAboveThreshold: false,
                badDuration: 0,
                wouldAlert: false,
                isCalibrated: false
            )
        }

        let scores = scoreAgainstBaseline(smoothed, baseline: baseline)
        let activeIssues = scores.issues
        let isAboveThreshold = !activeIssues.isEmpty

        var badDuration: TimeInterval = 0
        var wouldAlert = false

        if isAboveThreshold {
            if postureBadAt == nil {
                postureBadAt = date
            }
            badDuration = date.timeIntervalSince(postureBadAt ?? date)
            let sinceLastAlert = date.timeIntervalSince(lastPostureAlertAt)
            wouldAlert = badDuration >= postureAlertDelay && sinceLastAlert >= 30
            if wouldAlert {
                lastPostureAlertAt = date
                let primary = activeIssues[0]
                let extras = activeIssues.dropFirst().map(\.rawValue).joined(separator: ", ")
                let bodyText = extras.isEmpty
                    ? primary.alertBody
                    : "\(primary.alertBody) Also: \(extras)."
                Notifier.shared.send(title: primary.alertTitle, body: bodyText)
            }
        } else {
            postureBadAt = nil
        }

        return PostureDetectionSnapshot(
            joints: smoothed.joints,
            face: face,
            baseline: baseline,
            noseForwardOffset: smoothed.noseForwardOffset,
            shoulderElevation: smoothed.shoulderElevation,
            shoulderAsymmetry: smoothed.shoulderAsymmetry,
            shoulderWidth: smoothed.shoulderWidth,
            facePitch: smoothed.facePitch,
            forwardHeadScore: scores.forwardHead,
            raisedShouldersScore: scores.raisedShoulders,
            unevenShouldersScore: scores.unevenShoulders,
            roundedShouldersScore: scores.roundedShoulders,
            activeIssues: activeIssues,
            sensitivity: postureSensitivity,
            alertDelay: postureAlertDelay,
            isReliable: true,
            ignoredReason: nil,
            isAboveThreshold: isAboveThreshold,
            badDuration: badDuration,
            wouldAlert: wouldAlert,
            isCalibrated: true
        )
    }

    private func extractMetrics(
        from body: VNHumanBodyPoseObservation,
        face: VNFaceObservation?
    ) -> PostureMetrics? {
        let minConfidence: Float = 0.25

        func point(_ name: VNHumanBodyPoseObservation.JointName) -> VNRecognizedPoint? {
            guard let p = try? body.recognizedPoint(name), p.confidence >= minConfidence else { return nil }
            return p
        }

        guard
            let leftShoulder = point(.leftShoulder),
            let rightShoulder = point(.rightShoulder)
        else { return nil }

        let neck = point(.neck)
        let nose = point(.nose)

        // Prefer body-pose nose; fall back to face bounding-box center for forward-head when nose joint is weak.
        let noseX: Double
        if let nose {
            noseX = Double(nose.location.x)
        } else if let face {
            noseX = Double(face.boundingBox.midX)
        } else {
            return nil
        }

        let ls = leftShoulder.location
        let rs = rightShoulder.location
        let midShoulderX = (Double(ls.x) + Double(rs.x)) / 2
        let midShoulderY = (Double(ls.y) + Double(rs.y)) / 2
        let shoulderWidth = hypot(Double(ls.x - rs.x), Double(ls.y - rs.y))
        guard shoulderWidth > 0.02 else { return nil }

        let neckY: Double
        if let neck {
            neckY = Double(neck.location.y)
        } else {
            neckY = midShoulderY + 0.04
        }

        // Forward head: how far the nose sits ahead of the shoulder line in X.
        // Mirrored webcam: direction of "forward" is absolute offset magnitude relative to mid-shoulder.
        let noseForwardOffset = abs(noseX - midShoulderX) / shoulderWidth

        // Raised shoulders: shoulders closer to neck (or above) than baseline.
        // In Vision coords Y increases upward. Neck is usually above shoulders (higher Y).
        // elevation = midShoulderY - neckY  (more negative = shoulders lower / relaxed)
        let shoulderElevation = (midShoulderY - neckY) / shoulderWidth

        let shoulderAsymmetry = abs(Double(ls.y) - Double(rs.y)) / shoulderWidth

        var joints: [PostureJointPoint] = [
            PostureJointPoint(name: .leftShoulder, location: ls, confidence: leftShoulder.confidence),
            PostureJointPoint(name: .rightShoulder, location: rs, confidence: rightShoulder.confidence)
        ]
        if let neck {
            joints.append(PostureJointPoint(name: .neck, location: neck.location, confidence: neck.confidence))
        }
        if let nose {
            joints.append(PostureJointPoint(name: .nose, location: nose.location, confidence: nose.confidence))
        }
        if let leftEar = point(.leftEar) {
            joints.append(PostureJointPoint(name: .leftEar, location: leftEar.location, confidence: leftEar.confidence))
        }
        if let rightEar = point(.rightEar) {
            joints.append(PostureJointPoint(name: .rightEar, location: rightEar.location, confidence: rightEar.confidence))
        }

        return PostureMetrics(
            noseForwardOffset: noseForwardOffset,
            shoulderElevation: shoulderElevation,
            shoulderAsymmetry: shoulderAsymmetry,
            shoulderWidth: shoulderWidth,
            facePitch: face?.pitch?.doubleValue,
            joints: joints
        )
    }

    private func smooth(_ metrics: PostureMetrics) -> PostureMetrics {
        guard let previous = smoothedMetrics else { return metrics }
        let alpha = 0.35
        func ema(_ new: Double, _ old: Double) -> Double { alpha * new + (1 - alpha) * old }

        var pitch: Double?
        if let np = metrics.facePitch, let op = previous.facePitch {
            pitch = ema(np, op)
        } else {
            pitch = metrics.facePitch ?? previous.facePitch
        }

        return PostureMetrics(
            noseForwardOffset: ema(metrics.noseForwardOffset, previous.noseForwardOffset),
            shoulderElevation: ema(metrics.shoulderElevation, previous.shoulderElevation),
            shoulderAsymmetry: ema(metrics.shoulderAsymmetry, previous.shoulderAsymmetry),
            shoulderWidth: ema(metrics.shoulderWidth, previous.shoulderWidth),
            facePitch: pitch,
            joints: metrics.joints
        )
    }

    private func handleCalibrationSample(_ metrics: PostureMetrics) {
        let sample = PostureBaseline(
            noseForwardOffset: metrics.noseForwardOffset,
            shoulderElevation: metrics.shoulderElevation,
            shoulderAsymmetry: metrics.shoulderAsymmetry,
            shoulderWidth: metrics.shoulderWidth,
            facePitch: metrics.facePitch
        )
        pendingCalibrationSamples.append(sample)

        // ~2 seconds at ~3 fps
        guard pendingCalibrationSamples.count >= 6 else { return }

        isCalibrating = false
        let samples = pendingCalibrationSamples
        pendingCalibrationSamples.removeAll()

        func avg(_ keyPath: KeyPath<PostureBaseline, Double>) -> Double {
            samples.map { $0[keyPath: keyPath] }.reduce(0, +) / Double(samples.count)
        }

        let pitches = samples.compactMap(\.facePitch)
        let avgPitch = pitches.isEmpty ? nil : pitches.reduce(0, +) / Double(pitches.count)

        postureBaseline = PostureBaseline(
            noseForwardOffset: avg(\.noseForwardOffset),
            shoulderElevation: avg(\.shoulderElevation),
            shoulderAsymmetry: avg(\.shoulderAsymmetry),
            shoulderWidth: avg(\.shoulderWidth),
            facePitch: avgPitch
        )

        Notifier.shared.send(
            title: "Posture calibrated",
            body: "Baseline saved. You'll be notified when you slouch or tense your shoulders."
        )
    }

    private struct PostureScores {
        let forwardHead: Double
        let raisedShoulders: Double
        let unevenShoulders: Double
        let roundedShoulders: Double
        let issues: [PostureIssue]
    }

    /// Sensitivity 0.2…0.9 maps to how much deviation from baseline is tolerated.
    /// Higher sensitivity = stricter (alerts sooner).
    private func scoreAgainstBaseline(_ metrics: PostureMetrics, baseline: PostureBaseline) -> PostureScores {
        // Tolerance shrinks as sensitivity rises.
        let t = postureSensitivity.clamped(to: 0.2...0.9)
        let forwardTol = 0.18 + (1.0 - t) * 0.22          // ~0.40 loose → ~0.18 strict
        let elevationTol = 0.08 + (1.0 - t) * 0.14        // shoulders rising toward ears
        let asymmetryTol = 0.06 + (1.0 - t) * 0.10
        let widthShrinkTol = 0.08 + (1.0 - t) * 0.12      // rounded = narrower shoulder span

        let forwardDelta = metrics.noseForwardOffset - baseline.noseForwardOffset
        // Raised: elevation increases (shoulders move up toward neck → less negative / more positive)
        let elevationDelta = metrics.shoulderElevation - baseline.shoulderElevation
        let asymmetryDelta = metrics.shoulderAsymmetry - baseline.shoulderAsymmetry
        // Rounded: current width smaller than baseline
        let widthDelta = baseline.shoulderWidth - metrics.shoulderWidth
        let widthRatio = widthDelta / max(baseline.shoulderWidth, 0.001)

        // Optional pitch assist for forward head (looking down / chin out).
        var pitchBoost = 0.0
        if let currentPitch = metrics.facePitch, let basePitch = baseline.facePitch {
            // Pitch more negative often means chin down / head forward on Mac cameras.
            let pitchDelta = basePitch - currentPitch
            if pitchDelta > 0.12 {
                pitchBoost = min((pitchDelta - 0.12) / 0.25, 1.0) * 0.35
            }
        }

        let forwardHead = max(0, (forwardDelta - forwardTol) / max(forwardTol, 0.01)) + pitchBoost
        let raisedShoulders = max(0, (elevationDelta - elevationTol) / max(elevationTol, 0.01))
        let unevenShoulders = max(0, (asymmetryDelta - asymmetryTol) / max(asymmetryTol, 0.01))
        let roundedShoulders = max(0, (widthRatio - widthShrinkTol) / max(widthShrinkTol, 0.01))

        var issues: [PostureIssue] = []
        // Score > 0 means past tolerance; require a little margin to avoid flicker.
        if forwardHead > 0.15 { issues.append(.forwardHead) }
        if raisedShoulders > 0.15 { issues.append(.raisedShoulders) }
        if unevenShoulders > 0.15 { issues.append(.unevenShoulders) }
        if roundedShoulders > 0.15 { issues.append(.roundedShoulders) }

        // Sort by severity so the primary alert is the worst issue.
        issues.sort { lhs, rhs in
            score(for: lhs, scores: (forwardHead, raisedShoulders, unevenShoulders, roundedShoulders))
                > score(for: rhs, scores: (forwardHead, raisedShoulders, unevenShoulders, roundedShoulders))
        }

        return PostureScores(
            forwardHead: forwardHead,
            raisedShoulders: raisedShoulders,
            unevenShoulders: unevenShoulders,
            roundedShoulders: roundedShoulders,
            issues: issues
        )
    }

    private func score(
        for issue: PostureIssue,
        scores: (Double, Double, Double, Double)
    ) -> Double {
        switch issue {
        case .forwardHead: return scores.0
        case .raisedShoulders: return scores.1
        case .unevenShoulders: return scores.2
        case .roundedShoulders: return scores.3
        }
    }

    // MARK: - Preview

    private func publishPreview(mouth: MouthDetectionSnapshot?, posture: PostureDetectionSnapshot?) {
        guard previewEnabled, let onPreviewUpdate else { return }
        let snapshot = HabitPreviewSnapshot(mouth: mouth, posture: posture)
        DispatchQueue.main.async {
            onPreviewUpdate(snapshot)
        }
    }

    private enum Keys {
        static let mouthEnabled = "mouthEnabled"
        static let postureEnabled = "postureEnabled"
        static let mouthSensitivity = "sensitivity"
        static let mouthAlertDelay = "alertDelay"
        static let postureSensitivity = "postureSensitivity"
        static let postureAlertDelay = "postureAlertDelay"
        static let postureBaseline = "postureBaseline"
    }
}
