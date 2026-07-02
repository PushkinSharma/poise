import AppKit
import AVFoundation
import CoreImage
import UserNotifications
import Vision

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let monitor = MouthMonitor()
    private var settingsWindow: NSWindow?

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

    @objc private func testNotification() {
        Notifier.shared.send(title: "Mouth open", body: "This is what Face Monitor alerts will look like.")
    }

    @objc private func quit() {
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

        let sensitivity = NSSlider(value: monitor.sensitivity, minValue: 0.18, maxValue: 0.42, target: self, action: #selector(sensitivityChanged(_:)))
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

final class MouthMonitor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onStateChange: (() -> Void)?
    var sensitivity: Double {
        get { UserDefaults.standard.double(forKey: Keys.sensitivity).nonZero(or: 0.28) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.sensitivity) }
    }
    var alertDelay: Double {
        get { UserDefaults.standard.double(forKey: Keys.alertDelay).nonZero(or: 4.0) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.alertDelay) }
    }
    private(set) var isRunning = false

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let videoQueue = DispatchQueue(label: "local.pushkin.FaceMonitor.video")
    private let visionQueue = DispatchQueue(label: "local.pushkin.FaceMonitor.vision")
    private let ciContext = CIContext()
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

        session.commitConfiguration()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastProcessedAt) >= 0.35 else { return }
        lastProcessedAt = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNDetectFaceLandmarksRequest { [weak self] request, _ in
            self?.handleLandmarks(request: request, at: now)
        }

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        try? handler.perform([request])
    }

    private func handleLandmarks(request: VNRequest, at date: Date) {
        guard
            let observations = request.results as? [VNFaceObservation],
            let face = observations.first,
            let mouth = face.landmarks?.innerLips ?? face.landmarks?.outerLips
        else {
            mouthOpenedAt = nil
            return
        }

        let score = mouthOpenScore(from: mouth)
        if score >= sensitivity {
            if mouthOpenedAt == nil {
                mouthOpenedAt = date
            }

            let openDuration = date.timeIntervalSince(mouthOpenedAt ?? date)
            let sinceLastAlert = date.timeIntervalSince(lastAlertAt)
            if openDuration >= alertDelay && sinceLastAlert >= 20 {
                lastAlertAt = date
                Notifier.shared.send(title: "Mouth open", body: "Close your mouth and breathe through your nose.")
            }
        } else {
            mouthOpenedAt = nil
        }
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
