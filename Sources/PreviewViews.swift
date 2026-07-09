import AppKit
import AVFoundation
import Vision

final class PreviewOverlayView: NSView {
    private let faceLayer = CAShapeLayer()
    private let innerMouthLayer = CAShapeLayer()
    private let outerMouthLayer = CAShapeLayer()
    private let measureLayer = CAShapeLayer()
    private let skeletonLayer = CAShapeLayer()
    private let jointLayer = CAShapeLayer()

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        faceLayer.fillColor = nil
        faceLayer.lineWidth = 1.5
        innerMouthLayer.fillColor = nil
        innerMouthLayer.lineWidth = 2
        outerMouthLayer.fillColor = nil
        outerMouthLayer.lineWidth = 1.5
        outerMouthLayer.strokeColor = NSColor.systemCyan.cgColor
        measureLayer.fillColor = nil
        measureLayer.lineWidth = 1.5
        measureLayer.lineDashPattern = [6, 4]
        measureLayer.strokeColor = NSColor.systemYellow.cgColor

        skeletonLayer.fillColor = nil
        skeletonLayer.lineWidth = 2.5
        skeletonLayer.lineCap = .round
        skeletonLayer.lineJoin = .round

        jointLayer.fillColor = NSColor.white.cgColor
        jointLayer.strokeColor = NSColor.black.withAlphaComponent(0.4).cgColor
        jointLayer.lineWidth = 1

        layer?.addSublayer(faceLayer)
        layer?.addSublayer(outerMouthLayer)
        layer?.addSublayer(innerMouthLayer)
        layer?.addSublayer(measureLayer)
        layer?.addSublayer(skeletonLayer)
        layer?.addSublayer(jointLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(snapshot: HabitPreviewSnapshot?, imageRect: NSRect) {
        faceLayer.path = nil
        innerMouthLayer.path = nil
        outerMouthLayer.path = nil
        measureLayer.path = nil
        skeletonLayer.path = nil
        jointLayer.path = nil

        for layer in [faceLayer, innerMouthLayer, outerMouthLayer, measureLayer, skeletonLayer, jointLayer] {
            layer.frame = bounds
        }

        guard let snapshot, imageRect.width > 0, imageRect.height > 0 else { return }

        if let mouth = snapshot.mouth, let face = mouth.face {
            let countingColor = mouth.isAboveThreshold ? NSColor.systemRed : NSColor.systemGreen
            faceLayer.strokeColor = (mouth.isReliable ? countingColor : NSColor.systemOrange).cgColor
            faceLayer.path = boundingBoxPath(for: face.boundingBox, in: imageRect).cgPath

            if let outer = mouth.outerMouthLandmark {
                outerMouthLayer.path = landmarkPath(for: outer, faceBox: face.boundingBox, in: imageRect).cgPath
            }

            if let inner = mouth.mouthLandmark {
                innerMouthLayer.strokeColor = countingColor.withAlphaComponent(0.95).cgColor
                innerMouthLayer.path = landmarkPath(for: inner, faceBox: face.boundingBox, in: imageRect).cgPath
                if let measureRect = mouth.measureRect {
                    measureLayer.path = measureRectPath(for: measureRect, in: imageRect).cgPath
                }
            }
        }

        if let posture = snapshot.posture, !posture.joints.isEmpty {
            let bad = posture.isAboveThreshold
            skeletonLayer.strokeColor = (bad ? NSColor.systemRed : NSColor.systemMint).cgColor
            drawSkeleton(joints: posture.joints, in: imageRect)
        }
    }

    private func drawSkeleton(joints: [PostureJointPoint], in imageRect: NSRect) {
        var byName: [VNHumanBodyPoseObservation.JointName: CGPoint] = [:]
        for joint in joints {
            byName[joint.name] = joint.location
        }

        let path = NSBezierPath()
        let connections: [(VNHumanBodyPoseObservation.JointName, VNHumanBodyPoseObservation.JointName)] = [
            (.leftShoulder, .rightShoulder),
            (.leftShoulder, .neck),
            (.rightShoulder, .neck),
            (.neck, .nose),
            (.nose, .leftEar),
            (.nose, .rightEar)
        ]

        for (a, b) in connections {
            guard let pa = byName[a], let pb = byName[b] else { continue }
            path.move(to: viewPoint(fromImageNormalized: pa, in: imageRect))
            path.line(to: viewPoint(fromImageNormalized: pb, in: imageRect))
        }
        skeletonLayer.path = path.cgPath

        let dots = NSBezierPath()
        for joint in joints {
            let p = viewPoint(fromImageNormalized: joint.location, in: imageRect)
            let r: CGFloat = joint.name == .nose ? 5 : 4
            dots.appendOval(in: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }
        jointLayer.path = dots.cgPath
        jointLayer.fillColor = (skeletonLayer.strokeColor ?? NSColor.systemMint.cgColor)
    }

    private func aspectFitRect(for imageSize: CGSize, in bounds: NSRect) -> NSRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = NSSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return NSRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    func currentImageRect(imageSize: CGSize) -> NSRect {
        aspectFitRect(for: imageSize, in: bounds.insetBy(dx: 8, dy: 8))
    }

    private func viewPoint(fromImageNormalized point: CGPoint, in imageRect: NSRect) -> NSPoint {
        NSPoint(
            x: imageRect.maxX - point.x * imageRect.width,
            y: imageRect.minY + (1 - point.y) * imageRect.height
        )
    }

    private func boundingBoxPath(for box: CGRect, in imageRect: NSRect) -> NSBezierPath {
        let topLeft = viewPoint(fromImageNormalized: CGPoint(x: box.minX, y: box.maxY), in: imageRect)
        return NSBezierPath(rect: NSRect(
            origin: topLeft,
            size: NSSize(width: box.width * imageRect.width, height: box.height * imageRect.height)
        ))
    }

    private func landmarkPath(for landmark: VNFaceLandmarkRegion2D, faceBox: CGRect, in imageRect: NSRect) -> NSBezierPath {
        let path = NSBezierPath()
        let points = landmark.normalizedPoints
        guard let first = points.first else { return path }

        path.move(to: viewPoint(fromImageNormalized: imagePoint(for: first, in: faceBox), in: imageRect))
        for point in points.dropFirst() {
            path.line(to: viewPoint(fromImageNormalized: imagePoint(for: point, in: faceBox), in: imageRect))
        }
        path.close()
        return path
    }

    private func measureRectPath(for rect: CGRect, in imageRect: NSRect) -> NSBezierPath {
        let topLeft = viewPoint(fromImageNormalized: CGPoint(x: rect.minX, y: rect.maxY), in: imageRect)
        return NSBezierPath(rect: NSRect(
            origin: topLeft,
            size: NSSize(width: rect.width * imageRect.width, height: rect.height * imageRect.height)
        ))
    }

    private func imagePoint(for landmarkPoint: CGPoint, in faceBox: CGRect) -> CGPoint {
        CGPoint(
            x: faceBox.origin.x + landmarkPoint.x * faceBox.width,
            y: faceBox.origin.y + landmarkPoint.y * faceBox.height
        )
    }
}

final class PreviewContainerView: NSView {
    let previewLayer = AVCaptureVideoPreviewLayer()
    let overlayView = PreviewOverlayView()

    private var attachedSession: AVCaptureSession?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        previewLayer.videoGravity = .resizeAspect
        layer?.addSublayer(previewLayer)

        overlayView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(overlayView)
        NSLayoutConstraint.activate([
            overlayView.leadingAnchor.constraint(equalTo: leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: trailingAnchor),
            overlayView.topAnchor.constraint(equalTo: topAnchor),
            overlayView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        previewLayer.frame = bounds
    }

    func attach(session: AVCaptureSession) {
        guard attachedSession !== session else { return }
        attachedSession = session
        previewLayer.session = session

        guard let connection = previewLayer.connection else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = true
    }

    func update(snapshot: HabitPreviewSnapshot?, frameSize: CGSize) {
        let imageRect = overlayView.currentImageRect(imageSize: frameSize)
        overlayView.update(snapshot: snapshot, imageRect: imageRect)
    }
}

final class PreviewView: NSView {
    let containerView = PreviewContainerView()
    private let mouthScoreLabel = NSTextField(labelWithString: "Mouth: —")
    private let mouthStatusLabel = NSTextField(labelWithString: "")
    private let postureScoreLabel = NSTextField(labelWithString: "Posture: —")
    private let postureStatusLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        containerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(containerView)

        let labels = [mouthScoreLabel, mouthStatusLabel, postureScoreLabel, postureStatusLabel, detailLabel]
        for label in labels {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.isBezeled = false
            label.drawsBackground = false
            label.isEditable = false
            label.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
            label.textColor = .white
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }

        detailLabel.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        detailLabel.textColor = NSColor.white.withAlphaComponent(0.85)

        NSLayoutConstraint.activate([
            containerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            containerView.topAnchor.constraint(equalTo: topAnchor),
            containerView.bottomAnchor.constraint(equalTo: bottomAnchor),

            mouthScoreLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            mouthScoreLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            mouthScoreLabel.topAnchor.constraint(equalTo: topAnchor, constant: 10),

            mouthStatusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            mouthStatusLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            mouthStatusLabel.topAnchor.constraint(equalTo: mouthScoreLabel.bottomAnchor, constant: 2),

            postureScoreLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            postureScoreLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            postureScoreLabel.topAnchor.constraint(equalTo: mouthStatusLabel.bottomAnchor, constant: 8),

            postureStatusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            postureStatusLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            postureStatusLabel.topAnchor.constraint(equalTo: postureScoreLabel.bottomAnchor, constant: 2),

            detailLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            detailLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            detailLabel.topAnchor.constraint(equalTo: postureStatusLabel.bottomAnchor, constant: 6)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func attach(session: AVCaptureSession) {
        containerView.attach(session: session)
    }

    func update(snapshot: HabitPreviewSnapshot?, frameSize: CGSize) {
        containerView.update(snapshot: snapshot, frameSize: frameSize)

        guard let snapshot else {
            mouthScoreLabel.stringValue = "Mouth: waiting…"
            mouthStatusLabel.stringValue = ""
            postureScoreLabel.stringValue = "Posture: waiting…"
            postureStatusLabel.stringValue = ""
            detailLabel.stringValue = ""
            return
        }

        updateMouthLabels(snapshot.mouth)
        updatePostureLabels(snapshot.posture)

        var hints: [String] = []
        if snapshot.mouth != nil {
            hints.append("Cyan/green lips = mouth")
        }
        if snapshot.posture != nil {
            hints.append("Mint/red skeleton = posture")
        }
        detailLabel.stringValue = hints.joined(separator: "  ·  ")
    }

    private func updateMouthLabels(_ mouth: MouthDetectionSnapshot?) {
        guard let mouth else {
            mouthScoreLabel.stringValue = "Mouth: off"
            mouthStatusLabel.stringValue = ""
            mouthStatusLabel.textColor = .white
            return
        }

        let innerText = mouth.innerScore.map { String(format: "%.3f", $0) } ?? "—"
        let outerText = mouth.outerScore.map { String(format: "%.3f", $0) } ?? "—"
        mouthScoreLabel.stringValue = "Mouth  inner \(innerText)  outer \(outerText)  thr \(String(format: "%.3f", mouth.sensitivity))"

        if !mouth.isReliable {
            mouthStatusLabel.stringValue = "IGNORED · \(mouth.ignoredReason ?? "unreliable")"
            mouthStatusLabel.textColor = .systemOrange
        } else {
            let status = mouth.wouldAlert ? "WOULD ALERT" : (mouth.isAboveThreshold ? "OPEN (counting)" : "CLOSED")
            mouthStatusLabel.stringValue = "\(status) · \(String(format: "%.1f", mouth.openDuration))s / \(String(format: "%.1f", mouth.alertDelay))s"
            mouthStatusLabel.textColor = mouth.isAboveThreshold ? .systemRed : .white
        }
    }

    private func updatePostureLabels(_ posture: PostureDetectionSnapshot?) {
        guard let posture else {
            postureScoreLabel.stringValue = "Posture: off"
            postureStatusLabel.stringValue = ""
            postureStatusLabel.textColor = .white
            return
        }

        func fmt(_ value: Double?) -> String {
            guard let value else { return "—" }
            return String(format: "%.2f", value)
        }

        postureScoreLabel.stringValue =
            "Posture  fwd \(fmt(posture.forwardHeadScore))  raise \(fmt(posture.raisedShouldersScore))  uneven \(fmt(posture.unevenShouldersScore))  round \(fmt(posture.roundedShouldersScore))"

        if !posture.isCalibrated {
            postureStatusLabel.stringValue = posture.ignoredReason ?? "Calibrate first"
            postureStatusLabel.textColor = .systemOrange
        } else if !posture.isReliable {
            postureStatusLabel.stringValue = "IGNORED · \(posture.ignoredReason ?? "unreliable")"
            postureStatusLabel.textColor = .systemOrange
        } else if posture.isAboveThreshold {
            let issues = posture.activeIssues.map(\.rawValue).joined(separator: ", ")
            let status = posture.wouldAlert ? "WOULD ALERT" : "BAD (counting)"
            postureStatusLabel.stringValue = "\(status) · \(issues) · \(String(format: "%.1f", posture.badDuration))s / \(String(format: "%.1f", posture.alertDelay))s"
            postureStatusLabel.textColor = .systemRed
        } else {
            postureStatusLabel.stringValue = "GOOD · shoulders & head within baseline"
            postureStatusLabel.textColor = .systemGreen
        }
    }
}

final class PreviewViewController: NSViewController {
    private let monitor: HabitMonitor
    private let previewView = PreviewView()
    private let hintLabel = NSTextField(wrappingLabelWithString: "")
    private let calibrateButton = NSButton(title: "Calibrate Posture", target: nil, action: nil)

    init(monitor: HabitMonitor) {
        self.monitor = monitor
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        monitor.onPreviewUpdate = nil
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 640))

        previewView.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        calibrateButton.translatesAutoresizingMaskIntoConstraints = false

        hintLabel.stringValue = "Sit so both shoulders are visible. Calibrate while tall and relaxed, then try slouching / raising shoulders. Orange = ignored (won't alert). Red = counting toward a notification."
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.preferredMaxLayoutWidth = 520

        calibrateButton.bezelStyle = .rounded
        calibrateButton.target = self
        calibrateButton.action = #selector(calibrate)

        view.addSubview(previewView)
        view.addSubview(hintLabel)
        view.addSubview(calibrateButton)

        NSLayoutConstraint.activate([
            previewView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            previewView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            previewView.topAnchor.constraint(equalTo: view.topAnchor),
            previewView.bottomAnchor.constraint(equalTo: hintLabel.topAnchor, constant: -8),

            hintLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            hintLabel.trailingAnchor.constraint(equalTo: calibrateButton.leadingAnchor, constant: -10),
            hintLabel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),

            calibrateButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            calibrateButton.centerYAnchor.constraint(equalTo: hintLabel.centerYAnchor),
            calibrateButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 140)
        ])

        monitor.onPreviewUpdate = { [weak self] snapshot in
            guard let self else { return }
            self.previewView.update(snapshot: snapshot, frameSize: self.monitor.frameSize)
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        previewView.attach(session: monitor.captureSession)
    }

    @objc private func calibrate() {
        monitor.beginCalibration()
    }
}
