import AVFoundation
import SwiftUI

/// The camera picture with everything being tracked, live readings, and a log of what was flagged.
struct LiveView: View {
    private static let pictureWidth = 600.0
    @ObservedObject var monitor: Monitor

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                CameraPicture(monitor: monitor)
                    // A fixed height, because a flexible one collapses when the window resizes to fit.
                    .frame(width: Self.pictureWidth, height: Self.pictureWidth / monitor.aspectRatio)
                    .background(.black)
                CalibrationBar(monitor: monitor).padding(20)
            }
            .frame(width: Self.pictureWidth)
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Habit.allCases) { habit in
                    HabitRow(
                        habit: habit,
                        settings: monitor.preferences.habits[habit],
                        status: monitor.output.statuses[habit]
                    )
                }
                if monitor.preferences.standUp.isEnabled {
                    StandUpRow(
                        status: monitor.output.standUp,
                        interval: monitor.preferences.standUp.interval
                    ) { monitor.acknowledgeStandUpBreak() }
                }
                Divider()
                FlagList(history: monitor.history) { monitor.reportFalseAlarm($0) }
            }
            .padding(20)
            .frame(width: 320)
        }
        .fixedSize()
    }
}

private struct CalibrationBar: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(message).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if case .running(let fraction, _) = monitor.calibration { ProgressView(value: fraction) }
            }
            Spacer(minLength: 0)
            if case .running = monitor.calibration {
                Button("Cancel") { monitor.cancelCalibration() }
            } else {
                if monitor.isCalibrated {
                    Button(hasSecondScreen ? "Redo Second Screen" : "Add Second Screen") {
                        monitor.startCalibration(secondScreen: true)
                    }
                }
                Button(monitor.isCalibrated ? "Recalibrate" : "Calibrate") { monitor.startCalibration() }
                    .buttonStyle(.borderedProminent)
                    .disabled(monitor.state == .cameraDenied)
            }
        }
        .frame(minHeight: 56)
    }

    private var hasSecondScreen: Bool { monitor.baselines.count > 1 }

    private var title: String {
        switch monitor.calibration {
        case .running:
            return monitor.isCalibratingSecondScreen ? "Look at your second screen" : "Look at your main screen"
        case .done: return "Calibrated"
        case .failed: return "Calibration didn't work"
        case .idle: return monitor.isCalibrated ? "Watching your posture" : "Calibrate to start posture alerts"
        }
    }

    private var message: String {
        switch monitor.calibration {
        case .running(_, let hint): return hint ?? "Sit the way you want to sit, lips closed. Hold still until the chime."
        case .done:
            return hasSecondScreen
                ? "Both screens are set. Try slouching at each one and watch the bars."
                : "Use a laptop below a monitor? Add the second screen so looking down isn't mistaken for slouching."
        case .failed(let reason): return reason
        case .idle: break
        }
        if monitor.state != .running { return monitor.statusText }
        if let problem = monitor.output.problem { return problem }
        switch monitor.output.match {
        case .good: return "Matches a posture you marked as good."
        case .bad: return "Matches a posture you marked as bad."
        case nil: break
        }
        if hasSecondScreen, let screen = monitor.output.screen {
            return "Comparing with your good posture for the \(screen == 0 ? "main" : "second") screen."
        }
        return monitor.isCalibrated
            ? "Recalibrate if you change your chair, desk or laptop position."
            : "Sit tall and relaxed at your usual distance. It takes about 8 seconds."
    }
}

private struct HabitRow: View {
    let habit: Habit
    let settings: HabitSettings?
    let status: HabitStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(habit.title)
                Spacer()
                Text(note).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            ScoreBar(score: score, isBad: status?.isBad ?? false)
        }
        .accessibilityElement(children: .combine)
    }

    private var score: Double {
        if case .score(let score, _)? = status?.reading { return score }
        return 0
    }

    private var note: String {
        guard let settings, settings.isEnabled else { return "Off" }
        guard let status else { return "–" }
        switch status.reading {
        case .notCounted(let reason): return reason
        case .score(_, let detail):
            if status.isBad { return status.countdown(of: settings.delay) }
            return score == 0 ? detail ?? "Good" : "Good"
        }
    }
}

private extension HabitStatus {
    func countdown(of delay: TimeInterval) -> String {
        progress >= 1 ? "Flagged" : "\(Int(progress * delay)) of \(Int(delay)) s"
    }
}

private struct StandUpRow: View {
    let status: StandUpStatus?
    let interval: TimeInterval
    let onReset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Stand-up break")
                Spacer()
                Text(note).font(.callout).foregroundStyle(isDue ? .orange : .secondary).lineLimit(1)
                if showReset {
                    Button(isDue ? "Done" : "Reset", action: onReset).controlSize(.small)
                }
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary).frame(height: 6)
                    Capsule().fill(isDue ? Color.orange : Color.accentColor)
                        .frame(width: proxy.size.width * progress, height: 6)
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
    }

    private var isDue: Bool { status?.isDue ?? false }
    private var progress: Double { status?.progress ?? 0 }
    private var showReset: Bool { (status?.isDue ?? false) || (status?.sittingTime ?? 0) >= 60 }

    private var note: String {
        guard let status else { return "–" }
        let sat = Int(status.sittingTime / 60)
        let target = max(1, Int((interval / 60).rounded()))
        if status.isDue { return "Due (\(sat) min)" }
        return "\(sat) of \(target) min"
    }
}

private struct FlagList: View {
    @ObservedObject var history: FlagHistory
    let onFalseAlarm: (Habit) -> Void

    var body: some View {
        HStack {
            Text("Flagged").font(.headline)
            Spacer()
            if !history.flags.isEmpty { Button("Clear", action: history.clear).buttonStyle(.link) }
        }
        if history.flags.isEmpty {
            Text("Nothing yet. Alerts show up here with their time.").font(.callout).foregroundStyle(.secondary)
                .frame(height: 210, alignment: .top)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(history.flags) { flag in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(flag.title)
                                Text(caption(flag)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            // Only the latest flag of a habit can still be judged.
                            if !flag.isFalseAlarm, history.flags.first(where: { $0.habit == flag.habit })?.id == flag.id {
                                Button("False Alarm") { onFalseAlarm(flag.habit) }.controlSize(.small)
                            }
                        }
                    }
                }
            }
            .frame(height: 210)
        }
    }

    private func caption(_ flag: Flag) -> String {
        let isToday = Calendar.current.isDateInToday(flag.startedAt)
        var parts = [flag.startedAt.formatted(date: isToday ? .omitted : .abbreviated, time: .shortened)]
        if let end = flag.endedAt {
            let length = Duration.seconds(end.timeIntervalSince(flag.startedAt))
            parts.append("fixed after " + length.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 1)))
        } else if history.ongoing[flag.habit] == flag.id {
            parts.append("still going")
        }
        if flag.isFalseAlarm { parts.append("false alarm") }
        return parts.joined(separator: ", ")
    }
}

/// Score with a tick at the alert threshold.
private struct ScoreBar: View {
    let score: Double
    let isBad: Bool
    private let threshold = 0.66

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary).frame(height: 6)
                Capsule().fill(isBad ? Color.orange : Color.green)
                    .frame(width: proxy.size.width * min(score * threshold, 1), height: 6)
                Rectangle().fill(.primary.opacity(0.5)).frame(width: 1.5, height: 14)
                    .offset(x: proxy.size.width * threshold)
            }
        }
        .frame(height: 14)
        .animation(.easeOut(duration: 0.25), value: score)
    }
}

private struct CameraPicture: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        ZStack {
            CameraPreview(session: monitor.camera.session)
            Canvas { context, size in draw(monitor.overlay, in: &context, size) }
            if monitor.state != .running {
                Text(monitor.statusText).font(.title3).foregroundStyle(.white)
            }
        }
    }

    private func draw(_ overlay: FrameOverlay, in context: inout GraphicsContext, _ size: CGSize) {
        // Mirrored to match the preview.
        func place(_ point: CGPoint) -> CGPoint {
            CGPoint(x: (1 - point.x) * size.width, y: (1 - point.y) * size.height)
        }
        func isBad(_ habits: Habit...) -> Bool { habits.contains { monitor.output.statuses[$0]?.isBad == true } }
        func color(_ isBad: Bool) -> Color { isBad ? .orange : .green }
        func line(_ points: [CGPoint], _ color: Color, width: Double = 2.5, dash: [CGFloat] = []) {
            context.stroke(
                Path { $0.addLines(points) }, with: .color(color),
                style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash)
            )
        }
        func dot(_ point: CGPoint, _ color: Color, radius: Double) {
            context.fill(
                Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)),
                with: .color(color)
            )
        }
        /// Names the habit next to the body part that gave it away.
        func label(_ habit: Habit, at point: CGPoint) {
            guard let status = monitor.output.statuses[habit], status.isBad,
                  let delay = monitor.preferences.habits[habit]?.delay else { return }
            let text = context.resolve(
                Text("\(habit.title), \(status.countdown(of: delay))").font(.callout.bold()).foregroundColor(.black)
            )
            let measured = text.measure(in: size)
            let box = CGRect(
                x: min(max(point.x, 8), size.width - measured.width - 24),
                y: min(max(point.y, 8), size.height - measured.height - 16),
                width: measured.width + 16, height: measured.height + 8
            )
            context.fill(Path(roundedRect: box, cornerRadius: 6), with: .color(.orange))
            context.draw(text, at: CGPoint(x: box.midX, y: box.midY))
        }

        // Where the eyes and shoulders were when calibrated.
        if let screen = monitor.output.screen, monitor.baselines.indices.contains(screen) {
            let good = monitor.baselines[screen].features
            for height in [good.eyeY, good.shoulders?.midY].compactMap({ $0 }) {
                let y = (1 - height) * size.height
                line([CGPoint(x: 0, y: y), CGPoint(x: size.width, y: y)], .white.opacity(0.5), width: 1, dash: [6, 5])
            }
        }
        for bone in overlay.bones {
            line([place(bone.0), place(bone.1)], .white.opacity(0.7), width: 2)
            dot(place(bone.0), .white, radius: 3)
            dot(place(bone.1), .white, radius: 3)
        }
        for joint in overlay.hands { dot(place(joint), .cyan, radius: 2.5) }

        let head = color(isBad(.slouching, .headForward))
        if let box = overlay.faceBox {
            let corner = place(CGPoint(x: box.maxX, y: box.maxY))
            let rect = CGRect(x: corner.x, y: corner.y, width: box.width * size.width, height: box.height * size.height)
            context.stroke(Path(roundedRect: rect, cornerRadius: 8), with: .color(head), lineWidth: 1.5)
            label(.slouching, at: CGPoint(x: rect.maxX + 10, y: rect.minY))
            label(.headForward, at: CGPoint(x: rect.maxX + 10, y: rect.minY + 32))
            label(.mouthOpen, at: CGPoint(x: rect.maxX + 10, y: rect.maxY - 24))
        }
        let pupils = overlay.pupils.map(place)
        line(pupils, head)
        pupils.forEach { dot($0, head, radius: 4) }

        let lips = overlay.lips.map(place)
        if let first = lips.first { line(lips + [first], color(isBad(.mouthOpen))) }

        let shoulders = overlay.shoulders.map(place)
        line(shoulders, color(isBad(.shoulders)), width: 3)
        shoulders.forEach { dot($0, color(isBad(.shoulders)), radius: 5) }
        if let shoulder = shoulders.first { label(.shoulders, at: CGPoint(x: shoulder.x, y: shoulder.y + 12)) }
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> MirroredPreview { MirroredPreview(session: session) }
    func updateNSView(_ view: MirroredPreview, context: Context) {}
    static func dismantleNSView(_ view: MirroredPreview, coordinator: ()) { view.detach() }
}

/// Shows the camera like a mirror. The overlay is drawn mirrored, so the two must always agree.
private final class MirroredPreview: NSView {
    private let preview: AVCaptureVideoPreviewLayer
    private var observer: NSObjectProtocol?

    init(session: AVCaptureSession) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        preview.videoGravity = .resizeAspect
        layer = preview
        wantsLayer = true
        mirror()
        // The connection appears only once a camera is attached, usually after this view.
        observer = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.didStartRunningNotification, object: session, queue: .main
        ) { [weak self] _ in self?.mirror() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func detach() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        preview.session = nil
    }

    private func mirror() {
        guard let connection = preview.connection, connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = true
    }
}
