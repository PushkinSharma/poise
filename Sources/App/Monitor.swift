import AppKit
import AVFoundation
import Combine
import Vision

/// Connects the camera, the engine and the UI. Published state and methods belong to the main queue;
/// everything under "Camera queue" belongs to `camera.queue`.
final class Monitor: ObservableObject {
    enum State: Equatable {
        case off
        case starting
        case running
        case paused(until: Date)
        case failed(String)
        case cameraDenied
    }

    enum Calibration: Equatable {
        case idle
        case running(Double, hint: String?)
        case done
        case failed(String)
    }

    enum Capture {
        case idle, waiting, failed
    }

    @Published var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            preferences.save()
            pushConfig()
            if preferences.checkInterval != oldValue.checkInterval { updateContinuous() }
        }
    }
    @Published private(set) var state = State.off
    @Published private(set) var calibration = Calibration.idle
    @Published private(set) var isCalibratingSecondScreen = false
    @Published private(set) var capture = Capture.idle
    @Published private(set) var output = EngineOutput()
    @Published private(set) var overlay = FrameOverlay()
    @Published private(set) var aspectRatio = 4.0 / 3
    @Published private(set) var source: Camera.Source?
    let history = FlagHistory()
    let postures = PostureStore()
    let mouthLog = MouthLog()
    @Published var notificationsAllowed = true

    let camera = Camera()
    private let notifier = Notifier()
    private var pausedUntil: Date?
    private var resumeTimer: Timer?
    private var checkTimer: Timer?
    private var isLiveViewOpen = false
    private var awayReasons: Set<String> = []
    private var awaySince: Date?
    private var observers: [NSObjectProtocol] = []
    private var postureSubscription: AnyCancellable?

    var baselines: [Baseline] { source.flatMap { preferences.baselines[$0.calibrationKey] } ?? [] }
    var isCalibrated: Bool { !baselines.isEmpty }
    var badHabits: [Habit] {
        guard state == .running else { return [] }
        return Habit.allCases.filter { habit in
            // Wait until it is halfway to an alert, so the icon doesn't flicker with every movement.
            output.statuses[habit].map { $0.isBad && $0.progress >= 0.5 } ?? false
        }
    }

    init(preferences: Preferences = .load()) {
        self.preferences = preferences
    }

    func launch() {
        notifier.onResponse = { [weak self] in self?.handle($0) }
        notifier.setUp { [weak self] in self?.notificationsAllowed = $0 }
        camera.onFrame = { [weak self] in self?.process($0) }
        postureSubscription = postures.$examples.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.pushConfig() }
        observeSystem()
        pushConfig()
        updateContinuous()
        reconcile()
    }

    // MARK: - Controls

    func setMonitoring(_ isOn: Bool) {
        pausedUntil = nil
        preferences.isMonitoring = isOn
        reconcile()
    }

    func pause(for duration: TimeInterval) {
        pausedUntil = Date().addingTimeInterval(duration)
        reconcile()
    }

    func resume() {
        pausedUntil = nil
        reconcile()
    }

    func selectCamera(_ id: String) {
        preferences.cameraID = id
        reconcile()
    }

    /// While someone is watching, the camera stays on.
    func setLiveViewOpen(_ isOpen: Bool) {
        isLiveViewOpen = isOpen
        updateContinuous()
    }

    func reportFalseAlarm(_ habit: Habit) {
        preferences.habits[habit]?.reportFalseAlarm()
        history.markFalseAlarm(habit)
    }

    func acknowledgeStandUpBreak() {
        notifier.clearStandUp()
        if var status = output.standUp {
            status.sittingTime = 0
            status.isDue = false
            output.standUp = status
        }
        camera.queue.async { self.engine.acknowledgeStandUpBreak() }
    }

    func snoozeStandUpBreak(for duration: TimeInterval = StandUpTimer.snoozeDuration) {
        notifier.clearStandUp()
        if var status = output.standUp {
            status.isDue = false
            output.standUp = status
        }
        camera.queue.async { self.engine.snoozeStandUpBreak(for: duration) }
    }

    func startCalibration(secondScreen: Bool = false) {
        isCalibratingSecondScreen = secondScreen && isCalibrated
        calibration = .running(0, hint: nil)
        setMonitoring(true)
        camera.queue.async { self.shouldCalibrate = true }
    }

    func cancelCalibration() {
        calibration = .idle
        camera.queue.async {
            self.shouldCalibrate = false
            self.calibrator = nil
        }
    }

    var isCapturing: Bool { capture == .waiting }

    /// Photographs whatever posture the user is in five seconds from now.
    func capturePosture() {
        capture = .waiting
        setMonitoring(true)
        updateContinuous()
        let start = ProcessInfo.processInfo.systemUptime + 5
        camera.queue.async { self.captureWindow = start...(start + 10) }
    }

    func cancelCapture() { finishCapture(.idle) }

    private func finishCapture(_ result: Capture) {
        guard isCapturing else { return }
        capture = result
        camera.queue.async { self.captureWindow = nil }
        updateContinuous()
    }

    private func handle(_ response: Notifier.Response) {
        switch response {
        case .falseAlarm(let habit): reportFalseAlarm(habit)
        case .pause: pause(for: 30 * 60)
        case .recalibrate: onRecalibrateRequested?()
        case .tookBreak: acknowledgeStandUpBreak()
        case .snoozeBreak: snoozeStandUpBreak()
        }
    }

    var onRecalibrateRequested: (() -> Void)?

    // MARK: - Running state

    /// Brings the camera in line with what the user wants and whether anybody is there to watch.
    private func reconcile() {
        resumeTimer?.invalidate()
        checkTimer?.invalidate()
        guard preferences.isMonitoring else { return stop(.off) }
        if let until = pausedUntil, until > Date() {
            let timer = Timer(fire: until, interval: 0, repeats: false) { [weak self] _ in self?.resume() }
            RunLoop.main.add(timer, forMode: .common)
            resumeTimer = timer
            return stop(.paused(until: until))
        }
        pausedUntil = nil
        guard awayReasons.isEmpty else { return stop(.starting) }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            start()
        case .notDetermined:
            state = .starting
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                DispatchQueue.main.async { self?.reconcile() }
            }
        default:
            stop(.cameraDenied)
        }
    }

    private func start() {
        if state != .running { state = .starting }
        let preferredID = preferences.cameraID
        camera.queue.async {
            self.beginCheck()
            let result = Result { try self.camera.start(preferredID: preferredID) }
            if let source = try? result.get() { self.focalLength = source.focalLength }
            DispatchQueue.main.async {
                // Something may have stopped us while the camera was warming up.
                guard self.state == .starting || self.state == .running else { return }
                switch result {
                case .success(let source):
                    let isNew = self.source?.calibrationKey != source.calibrationKey
                    if isNew { self.source = source }
                    if self.state != .running { self.state = .running }
                    if isNew { self.pushConfig() }
                case .failure(let error):
                    self.stop(.failed(error.localizedDescription))
                }
            }
        }
    }

    private func stop(_ newState: State) {
        state = newState
        output = EngineOutput()
        overlay = FrameOverlay()
        if case .running = calibration { cancelCalibration() }
        if newState != .starting {
            cancelCapture()
            notifier.clearStandUp()
            camera.queue.async {
                self.engine.resetStandUpTimer()
                self.camera.stop()
            }
        } else {
            camera.queue.async {
                self.engine.pauseStandUpTimer()
                self.camera.stop()
            }
        }
    }

    // MARK: - Resting between checks

    private var isContinuous: Bool { isLiveViewOpen || isCapturing || preferences.checkInterval == 0 }

    private func updateContinuous() {
        let isContinuous = isContinuous
        let isLive = isLiveViewOpen
        camera.queue.async {
            self.staysOn = isContinuous
            self.isLive = isLive
        }
        if isContinuous { reconcile() }
    }

    /// The camera has just been switched off after a check.
    private func rest(sawFace: Bool) {
        guard state == .running, awayReasons.isEmpty else { return }
        if isContinuous { return reconcile() }
        overlay = FrameOverlay()
        // Nobody is there, so there is even less reason to look often.
        let timer = Timer(timeInterval: preferences.checkInterval * (sawFace ? 1 : 2), repeats: false) { [weak self] _ in
            self?.checkAgain()
        }
        // Lets macOS wake up once for several apps.
        timer.tolerance = timer.timeInterval * 0.2
        checkTimer?.invalidate()
        RunLoop.main.add(timer, forMode: .common)
        checkTimer = timer
    }

    private func checkAgain() {
        if preferences.quietDuringCalls, Microphone.isInUse {
            output = EngineOutput(problem: Self.callReason)
            rest(sawFace: true)
        } else {
            reconcile()
        }
    }

    private func observeSystem() {
        func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping () -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in action() })
        }
        func away(_ center: NotificationCenter, _ reason: String, from: Notification.Name, until: Notification.Name) {
            observe(center, from) { [weak self] in
                guard let self else { return }
                if self.awayReasons.isEmpty { self.awaySince = Date() }
                self.awayReasons.insert(reason)
                self.reconcile()
            }
            observe(center, until) { [weak self] in
                guard let self else { return }
                self.awayReasons.remove(reason)
                if self.awayReasons.isEmpty {
                    if let since = self.awaySince, Date().timeIntervalSince(since) >= StandUpTimer.breakDuration {
                        self.acknowledgeStandUpBreak()
                    }
                    self.awaySince = nil
                }
                self.reconcile()
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        away(workspace, "asleep", from: NSWorkspace.screensDidSleepNotification, until: NSWorkspace.screensDidWakeNotification)
        away(workspace, "switched user", from: NSWorkspace.sessionDidResignActiveNotification, until: NSWorkspace.sessionDidBecomeActiveNotification)
        away(
            DistributedNotificationCenter.default(), "locked",
            from: .init("com.apple.screenIsLocked"), until: .init("com.apple.screenIsUnlocked")
        )

        observe(.default, AVCaptureDevice.wasConnectedNotification) { [weak self] in self?.reconcile() }
        observe(.default, AVCaptureDevice.wasDisconnectedNotification) { [weak self] in self?.reconcile() }
        observe(.default, AVCaptureSession.runtimeErrorNotification) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.reconcile() }
        }
    }

    private func pushConfig() {
        let cameraID = source?.cameraID
        let examples = postures.examples.filter { $0.cameraID == cameraID }
        let config = EngineConfig(
            habits: preferences.habits, baselines: baselines, examples: examples, standUp: preferences.standUp
        )
        if !preferences.standUp.isEnabled {
            notifier.clearStandUp()
            output.standUp = nil
        }
        // A growing pile of unanswered photos helps nobody.
        let collects = preferences.collectsPostures && postures.unanswered.count < PostureStore.maximumUnanswered
        let quietDuringCalls = preferences.quietDuringCalls
        camera.queue.async {
            self.engine.config = config
            self.quietDuringCalls = quietDuringCalls
            self.collectsPostures = collects
        }
    }

    // MARK: - Camera queue

    private static let callReason = "Quiet while the microphone is in use"
    private static let frameInterval: TimeInterval = 0.25
    /// Keeps the overlay close to the video.
    private static let liveFrameInterval: TimeInterval = 0.125
    /// The first frames are often too dark while the exposure settles.
    private static let warmUp: TimeInterval = 0.4
    private static let framesPerCheck = 5

    private let analyzer = FrameAnalyzer()
    private let lid = LidAngleSensor()
    private var engine = HabitEngine()
    private var calibrator: Calibrator?
    private var shouldCalibrate = false
    private var collector = PostureCollector()
    private var mouthSampler = MouthSampler()
    private var collectsPostures = false
    private var captureWindow: ClosedRange<TimeInterval>?
    private var quietDuringCalls = true
    private var lastFrameAt: TimeInterval = 0
    private var staysOn = false
    private var isLive = false
    private var focalLength = 1.27
    private var checkStartedAt: TimeInterval?
    private var checkFrames = 0
    private var checkSawFace = false

    private func beginCheck() {
        guard !camera.session.isRunning else { return }
        checkStartedAt = nil
        checkFrames = 0
        checkSawFace = false
    }

    private func process(_ buffer: CVPixelBuffer) {
        let now = ProcessInfo.processInfo.systemUptime
        // Frames still in flight after switching off belong to no check.
        guard camera.session.isRunning else { return }
        let startedAt = checkStartedAt ?? now
        checkStartedAt = startedAt
        guard now - startedAt >= Self.warmUp,
              now - lastFrameAt >= (isLive ? Self.liveFrameInterval : Self.frameInterval) else { return }
        lastFrameAt = now
        checkFrames += 1

        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
        guard let (frame, overlay) = try? analyzer.analyze(handler, size: size, detailed: isLive) else {
            endCheck(sawFace: checkSawFace)
            return
        }
        if case .face = frame { checkSawFace = true }

        let lidAngle = lid.degrees
        var progress: Calibrator.Progress?
        if shouldCalibrate {
            var current = calibrator ?? Calibrator(now: now)
            let step = current.add(frame, lidAngle: lidAngle, focalLength: focalLength, now: now)
            calibrator = current
            if case .collecting = step {} else { shouldCalibrate = false; calibrator = nil }
            progress = step
        }

        let quietReason = progress != nil ? "Calibrating"
            : quietDuringCalls && Microphone.isInUse ? Self.callReason : nil
        let output = engine.process(frame, lidAngle: lidAngle, quietReason: quietReason, now: now)
        DispatchQueue.main.async { self.receive(output, overlay, size, progress) }
        if progress == nil { photographIfNeeded(output, buffer, now) }

        // Nothing is counted during calls or calibration, so those say nothing about the habit.
        let delay = engine.config.habits[.mouthOpen]?.delay ?? 0
        if quietReason == nil {
            record(mouthSampler.observe(output.statuses[.mouthOpen], delay: delay, now: now))
        }

        if !output.needsCloserLook { endCheck(sawFace: checkSawFace) }
    }

    private func record(_ mouthWasOpen: Bool?) {
        guard let mouthWasOpen else { return }
        DispatchQueue.main.async { self.mouthLog.add(isOpen: mouthWasOpen) }
    }

    private func photographIfNeeded(_ output: EngineOutput, _ buffer: CVPixelBuffer, _ now: TimeInterval) {
        var isRequested = false
        if let window = captureWindow, now >= window.lowerBound {
            if now > window.upperBound {
                captureWindow = nil
                DispatchQueue.main.async {
                    NSSound(named: "Basso")?.play()
                    self.finishCapture(.failed)
                }
                return
            }
            isRequested = true
        }
        guard let signature = output.signature else { return }
        if !isRequested {
            // Don't photograph somebody who is on a call or whose capture is still counting down.
            guard collectsPostures, captureWindow == nil, output.problem == nil else { return }
            let known = engine.calibratedSignatures + engine.config.examples.map(\.signature)
            guard collector.observe(signature, known: known, time: now) else { return }
        }
        guard let photo = PostureStore.jpeg(from: buffer) else { return }
        if isRequested { captureWindow = nil }
        let guess = output.guess
        DispatchQueue.main.async { self.save(signature, guess, photo, isRequested: isRequested) }
    }

    private func endCheck(sawFace: Bool) {
        guard !staysOn, !shouldCalibrate, checkFrames >= Self.framesPerCheck else { return }
        camera.stop()
        record(mouthSampler.finish())
        DispatchQueue.main.async { self.rest(sawFace: sawFace) }
    }

    // MARK: - Results

    private func receive(_ output: EngineOutput, _ overlay: FrameOverlay, _ size: CGSize, _ progress: Calibrator.Progress?) {
        guard state == .running else { return }
        self.output = output
        self.overlay = overlay
        if aspectRatio != size.width / size.height { aspectRatio = size.width / size.height }

        if let progress, case .running = calibration { receive(progress) }
        for event in output.events {
            switch event {
            case .alert(let habit, let detail, let suggestRecalibration):
                history.begin(habit, detail: detail)
                notifier.alert(
                    habit, detail: detail, suggestRecalibration: suggestRecalibration, sound: preferences.playsSound
                )
            case .recovered(let habit):
                notifier.clear(habit)
                history.end(habit)
            case .screenMoved:
                notifier.screenMoved()
            case .standUpReminder(let minutes, let suggestion):
                notifier.standUpReminder(minutes: minutes, suggestion: suggestion, sound: preferences.playsSound)
            case .standUpCleared:
                notifier.clearStandUp()
            }
        }
    }

    private func save(_ signature: PostureSignature, _ guess: Verdict, _ photo: Data, isRequested: Bool) {
        // Cancelled while the photo was being taken.
        if isRequested, !isCapturing { return }
        guard let source else { return }
        let example = PostureExample(
            signature: signature, cameraID: source.cameraID, capturedAt: Date(), guess: guess
        )
        let isSaved = (try? postures.add(example, photo: photo)) != nil
        if isRequested {
            NSSound(named: isSaved ? "Glass" : "Basso")?.play()
            finishCapture(isSaved ? .idle : .failed)
        }
    }

    private func receive(_ progress: Calibrator.Progress) {
        switch progress {
        case .collecting(let fraction, let hint):
            calibration = .running(fraction, hint: hint)
        case .failed(let reason):
            calibration = .failed(reason)
            NSSound(named: "Basso")?.play()
        case .finished(let baseline):
            calibration = .done
            // Heard even when the user is looking at the other screen.
            NSSound(named: "Glass")?.play()
            notifier.clearRecalibrationHint()
            if let source {
                preferences.baselines[source.calibrationKey] = (isCalibratingSecondScreen ? [baselines[0]] : []) + [baseline]
            }
        }
    }
}
