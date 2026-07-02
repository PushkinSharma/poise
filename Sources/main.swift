import AppKit
import AVFoundation
import UserNotifications
import Vision

struct MouthDetectionSnapshot {
    let face: VNFaceObservation?
    let mouthLandmark: VNFaceLandmarkRegion2D?
    let usesInnerLips: Bool
    let score: Double
    let sensitivity: Double
    let alertDelay: Double
    let isAboveThreshold: Bool
    let openDuration: TimeInterval
    let wouldAlert: Bool
    let measureRect: CGRect?
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let monitor = MouthMonitor()
    private var settingsWindow: NSWindow?
    private var previewWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureStatusItem()
        requestNotificationPermission()
        monitor.onStateChange = { [weak self] in
            DispatchQueue.main.async {
                self?.refreshMenu()
            }
        }
    }

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "Mouth: Off"
        refreshMenu()
    }

    private func refreshMenu() {
        statusItem.button?.title = monitor.isRunning ? "Mouth: On" : "Mouth: Off"

        let menu = NSMenu()
        let toggleTitle = monitor.isRunning ? "Stop Monitoring" : "Start Monitoring"
        menu.addItem(NSMenuItem(title: toggleTitle, action: #selector(toggleMonitoring), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Settings...", action: #selector(showSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Detection Preview...", action: #selector(showPreview), keyEquivalent: "p"))
        menu.addItem(NSMenuItem(title: "Test Notification", action: #selector(testNotification), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        statusItem.menu = menu
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    @objc private func toggleMonitoring() {
        monitor.isRunning ? monitor.stop() : monitor.start()
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let viewController = SettingsViewController(monitor: monitor)
            let window = NSWindow(contentViewController: viewController)
            window.title = "Face Monitor Settings"
            window.styleMask = [.titled, .closable]
            window.setContentSize(NSSize(width: 360, height: 220))
            window.center()
            settingsWindow = window
        }

        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func showPreview() {
        if previewWindow == nil {
            let viewController = PreviewViewController(monitor: monitor)
            let window = NSWindow(contentViewController: viewController)
            window.title = "Face Monitor Preview"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 520, height: 560))
            window.minSize = NSSize(width: 400, height: 440)
            window.center()
            window.isReleasedWhenClosed = false
            previewWindow = window
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(previewWindowWillClose(_:)),
                name: NSWindow.willCloseNotification,
                object: window
            )
        }

        if !monitor.isRunning {
            monitor.start()
        }
        monitor.previewEnabled = true
        previewWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func previewWindowWillClose(_ notification: Notification) {
        monitor.previewEnabled = false
    }

    @objc private func testNotification() {
        Notifier.shared.send(title: "Mouth open", body: "This is what Face Monitor alerts will look like.")
    }

    @objc private func quit() {
        monitor.previewEnabled = false
        monitor.stop()
        NSApp.terminate(nil)
    }
}

final class SettingsViewController: NSViewController {
    private let monitor: MouthMonitor
    private let sensitivityLabel = NSTextField(labelWithString: "")
    private let delayLabel = NSTextField(labelWithString: "")

    init(monitor: MouthMonitor) {
        self.monitor = monitor
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 220))

        let title = NSTextField(labelWithString: "Mouth-open detection")
        title.font = .boldSystemFont(ofSize: 16)

        let sensitivity = NSSlider(value: monitor.sensitivity, minValue: 0.12, maxValue: 0.42, target: self, action: #selector(sensitivityChanged(_:)))
        sensitivity.numberOfTickMarks = 7
        sensitivity.allowsTickMarkValuesOnly = false

        let delay = NSSlider(value: monitor.alertDelay, minValue: 1.0, maxValue: 8.0, target: self, action: #selector(delayChanged(_:)))
        delay.numberOfTickMarks = 8
        delay.allowsTickMarkValuesOnly = false

        let stack = NSStackView(views: [
            title,
            labeledRow("Sensitivity", valueLabel: sensitivityLabel),
            sensitivity,
            labeledRow("Alert delay", valueLabel: delayLabel),
            delay,
            NSTextField(wrappingLabelWithString: "Frames stay on your Mac. The app samples the camera a few times per second and only sends an alert after sustained mouth opening.")
        ])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor)
        ])

        updateLabels()
    }

    private func labeledRow(_ text: String, valueLabel: NSTextField) -> NSStackView {
        let label = NSTextField(labelWithString: text)
        let row = NSStackView(views: [label, NSView(), valueLabel])
        row.orientation = .horizontal
        return row
    }

    @objc private func sensitivityChanged(_ sender: NSSlider) {
        monitor.sensitivity = sender.doubleValue
        updateLabels()
    }

    @objc private func delayChanged(_ sender: NSSlider) {
        monitor.alertDelay = sender.doubleValue
        updateLabels()
    }

    private func updateLabels() {
        sensitivityLabel.stringValue = String(format: "%.2f", monitor.sensitivity)
        delayLabel.stringValue = String(format: "%.1fs", monitor.alertDelay)
    }
}

final class PreviewOverlayView: NSView {
    private let faceLayer = CAShapeLayer()
    private let mouthLayer = CAShapeLayer()
    private let measureLayer = CAShapeLayer()

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        faceLayer.fillColor = nil
        faceLayer.lineWidth = 1.5
        mouthLayer.fillColor = nil
        mouthLayer.lineWidth = 2
        measureLayer.fillColor = nil
        measureLayer.lineWidth = 1.5
        measureLayer.lineDashPattern = [6, 4]
        measureLayer.strokeColor = NSColor.systemYellow.cgColor

        layer?.addSublayer(faceLayer)
        layer?.addSublayer(mouthLayer)
        layer?.addSublayer(measureLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(snapshot: MouthDetectionSnapshot?, imageRect: NSRect) {
        faceLayer.path = nil
        mouthLayer.path = nil
        measureLayer.path = nil
        faceLayer.frame = bounds
        mouthLayer.frame = bounds
        measureLayer.frame = bounds

        guard let snapshot, let face = snapshot.face, imageRect.width > 0, imageRect.height > 0 else { return }

        let strokeColor = snapshot.isAboveThreshold ? NSColor.systemRed : NSColor.systemGreen
        faceLayer.strokeColor = strokeColor.cgColor
        mouthLayer.strokeColor = strokeColor.withAlphaComponent(0.9).cgColor

        faceLayer.path = boundingBoxPath(for: face.boundingBox, in: imageRect).cgPath

        if let mouth = snapshot.mouthLandmark {
            mouthLayer.path = landmarkPath(for: mouth, faceBox: face.boundingBox, in: imageRect).cgPath
            if let measureRect = snapshot.measureRect {
                measureLayer.path = measureRectPath(for: measureRect, in: imageRect).cgPath
            }
        }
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

    func update(snapshot: MouthDetectionSnapshot?, frameSize: CGSize) {
        let imageRect = overlayView.currentImageRect(imageSize: frameSize)
        overlayView.update(snapshot: snapshot, imageRect: imageRect)
    }
}

final class PreviewView: NSView {
    let containerView = PreviewContainerView()
    private let scoreLabel = NSTextField(labelWithString: "Score: —")
    private let statusLabel = NSTextField(labelWithString: "Status: —")
    private let detailLabel = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        containerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(containerView)

        for label in [scoreLabel, statusLabel, detailLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.isBezeled = false
            label.drawsBackground = false
            label.isEditable = false
            label.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
            label.textColor = .white
            addSubview(label)
        }

        NSLayoutConstraint.activate([
            containerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            containerView.topAnchor.constraint(equalTo: topAnchor),
            containerView.bottomAnchor.constraint(equalTo: bottomAnchor),

            scoreLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            scoreLabel.topAnchor.constraint(equalTo: topAnchor, constant: 12),

            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            statusLabel.topAnchor.constraint(equalTo: scoreLabel.bottomAnchor, constant: 4),

            detailLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            detailLabel.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 4)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func attach(session: AVCaptureSession) {
        containerView.attach(session: session)
    }

    func update(snapshot: MouthDetectionSnapshot?, frameSize: CGSize) {
        containerView.update(snapshot: snapshot, frameSize: frameSize)

        guard let snapshot else {
            scoreLabel.stringValue = "Score: —"
            statusLabel.stringValue = "Status: waiting for camera…"
            detailLabel.stringValue = ""
            return
        }

        let status = snapshot.wouldAlert ? "WOULD ALERT" : (snapshot.isAboveThreshold ? "OPEN (counting)" : "CLOSED")
        let lips = snapshot.usesInnerLips ? "inner lips" : "outer lips"
        scoreLabel.stringValue = "Score: \(String(format: "%.3f", snapshot.score))  ·  Threshold: \(String(format: "%.3f", snapshot.sensitivity))"
        statusLabel.stringValue = "Status: \(status)  ·  Open for: \(String(format: "%.1f", snapshot.openDuration))s / \(String(format: "%.1f", snapshot.alertDelay))s"
        detailLabel.stringValue = "Measuring \(lips) height ÷ width (yellow dashed box)"
        statusLabel.textColor = snapshot.isAboveThreshold ? .systemRed : .white
    }
}

final class PreviewViewController: NSViewController {
    private let monitor: MouthMonitor
    private let previewView = PreviewView()
    private let hintLabel = NSTextField(wrappingLabelWithString: "")

    init(monitor: MouthMonitor) {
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
        view = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 560))

        previewView.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.stringValue = "Green = below threshold (ignored). Red = above threshold (timer running). Yellow dashed box = height ÷ width measurement. Adjust sliders in Settings while watching the score."
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.font = .systemFont(ofSize: 11)

        view.addSubview(previewView)
        view.addSubview(hintLabel)

        NSLayoutConstraint.activate([
            previewView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            previewView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            previewView.topAnchor.constraint(equalTo: view.topAnchor),
            hintLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            hintLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            hintLabel.topAnchor.constraint(equalTo: previewView.bottomAnchor, constant: 8),
            hintLabel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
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
}

final class MouthMonitor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onStateChange: (() -> Void)?
    var onPreviewUpdate: ((MouthDetectionSnapshot) -> Void)?
    var previewEnabled = false
    var frameSize = CGSize(width: 4, height: 3)
    var captureSession: AVCaptureSession { session }
    var sensitivity: Double {
        get { UserDefaults.standard.double(forKey: Keys.sensitivity).nonZero(or: 0.22) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.sensitivity) }
    }
    var alertDelay: Double {
        get { UserDefaults.standard.double(forKey: Keys.alertDelay).nonZero(or: 3.0) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.alertDelay) }
    }
    private(set) var isRunning = false

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let videoQueue = DispatchQueue(label: "local.pushkin.FaceMonitor.video")
    private let visionQueue = DispatchQueue(label: "local.pushkin.FaceMonitor.vision")
    private var lastProcessedAt = Date.distantPast
    private var mouthOpenedAt: Date?
    private var lastAlertAt = Date.distantPast
    private var isConfigured = false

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
            Notifier.shared.send(title: "Camera permission needed", body: "Enable camera access for Face Monitor in System Settings.")
        }
    }

    func stop() {
        guard isRunning else { return }
        session.stopRunning()
        isRunning = false
        mouthOpenedAt = nil
        onStateChange?()
    }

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
                Notifier.shared.send(title: "Face Monitor could not start", body: error.localizedDescription)
            }
        }
    }

    private func configureSession() throws {
        session.beginConfiguration()
        session.sessionPreset = .low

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

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastProcessedAt) >= 0.35 else { return }
        lastProcessedAt = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNDetectFaceLandmarksRequest { [weak self] request, _ in
            self?.handleLandmarks(request: request, at: now)
        }

        let handler = VNImageRequestHandler(
            cvPixelBuffer: pixelBuffer,
            orientation: captureOrientation,
            options: [:]
        )
        try? handler.perform([request])
    }

    private func handleLandmarks(request: VNRequest, at date: Date) {
        let face = (request.results as? [VNFaceObservation])?.first
        let innerLips = face?.landmarks?.innerLips
        let outerLips = face?.landmarks?.outerLips
        let mouth = innerLips ?? outerLips

        guard let face, let mouth else {
            mouthOpenedAt = nil
            publishPreview(
                face: face,
                mouth: mouth,
                usesInnerLips: innerLips != nil,
                score: 0,
                openDuration: 0,
                wouldAlert: false
            )
            return
        }

        let score = mouthOpenScore(from: mouth)
        let isAboveThreshold = score >= sensitivity
        var openDuration: TimeInterval = 0
        var wouldAlert = false

        if isAboveThreshold {
            if mouthOpenedAt == nil {
                mouthOpenedAt = date
            }

            openDuration = date.timeIntervalSince(mouthOpenedAt ?? date)
            let sinceLastAlert = date.timeIntervalSince(lastAlertAt)
            wouldAlert = openDuration >= alertDelay && sinceLastAlert >= 20
            if wouldAlert {
                lastAlertAt = date
                Notifier.shared.send(title: "Mouth open", body: "Close your mouth and breathe through your nose.")
            }
        } else {
            mouthOpenedAt = nil
        }

        publishPreview(
            face: face,
            mouth: mouth,
            usesInnerLips: innerLips != nil,
            score: score,
            openDuration: openDuration,
            wouldAlert: wouldAlert
        )
    }

    private func publishPreview(
        face: VNFaceObservation?,
        mouth: VNFaceLandmarkRegion2D?,
        usesInnerLips: Bool,
        score: Double,
        openDuration: TimeInterval,
        wouldAlert: Bool
    ) {
        guard previewEnabled, let onPreviewUpdate else { return }

        let measureRect = mouth.flatMap { mouthMeasureRect(for: $0, face: face) }
        let snapshot = MouthDetectionSnapshot(
            face: face,
            mouthLandmark: mouth,
            usesInnerLips: usesInnerLips,
            score: score,
            sensitivity: sensitivity,
            alertDelay: alertDelay,
            isAboveThreshold: score >= sensitivity,
            openDuration: openDuration,
            wouldAlert: wouldAlert,
            measureRect: measureRect
        )

        DispatchQueue.main.async {
            onPreviewUpdate(snapshot)
        }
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

    private enum Keys {
        static let sensitivity = "sensitivity"
        static let alertDelay = "alertDelay"
    }
}

final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    private override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func send(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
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

private extension Double {
    func nonZero(or fallback: Double) -> Double {
        self == 0 ? fallback : self
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
withExtendedLifetime(appDelegate) {
    app.run()
}
