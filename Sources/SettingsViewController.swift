import AppKit

final class SettingsViewController: NSViewController {
    private let monitor: HabitMonitor

    private let mouthSensitivityLabel = NSTextField(labelWithString: "")
    private let mouthDelayLabel = NSTextField(labelWithString: "")
    private let postureSensitivityLabel = NSTextField(labelWithString: "")
    private let postureDelayLabel = NSTextField(labelWithString: "")
    private let calibrationStatusLabel = NSTextField(wrappingLabelWithString: "")

    private var mouthEnabledButton: NSButton!
    private var postureEnabledButton: NSButton!

    init(monitor: HabitMonitor) {
        self.monitor = monitor
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 520))

        mouthEnabledButton = NSButton(
            checkboxWithTitle: "Monitor mouth open",
            target: self,
            action: #selector(mouthEnabledChanged(_:))
        )
        mouthEnabledButton.state = monitor.mouthEnabled ? .on : .off

        postureEnabledButton = NSButton(
            checkboxWithTitle: "Monitor posture",
            target: self,
            action: #selector(postureEnabledChanged(_:))
        )
        postureEnabledButton.state = monitor.postureEnabled ? .on : .off

        let mouthTitle = sectionTitle("Mouth")
        let mouthSensitivity = NSSlider(
            value: monitor.mouthSensitivity,
            minValue: 0.12,
            maxValue: 0.42,
            target: self,
            action: #selector(mouthSensitivityChanged(_:))
        )
        mouthSensitivity.numberOfTickMarks = 7

        let mouthDelay = NSSlider(
            value: monitor.mouthAlertDelay,
            minValue: 1.0,
            maxValue: 8.0,
            target: self,
            action: #selector(mouthDelayChanged(_:))
        )
        mouthDelay.numberOfTickMarks = 8

        let postureTitle = sectionTitle("Posture")
        let postureSensitivity = NSSlider(
            value: monitor.postureSensitivity,
            minValue: 0.25,
            maxValue: 0.85,
            target: self,
            action: #selector(postureSensitivityChanged(_:))
        )
        postureSensitivity.numberOfTickMarks = 7

        let postureDelay = NSSlider(
            value: monitor.postureAlertDelay,
            minValue: 3.0,
            maxValue: 20.0,
            target: self,
            action: #selector(postureDelayChanged(_:))
        )
        postureDelay.numberOfTickMarks = 8

        let calibrateButton = NSButton(
            title: "Calibrate Posture Now",
            target: self,
            action: #selector(calibrate)
        )
        calibrateButton.bezelStyle = .rounded

        let clearButton = NSButton(
            title: "Clear Calibration",
            target: self,
            action: #selector(clearCalibration)
        )
        clearButton.bezelStyle = .rounded

        let buttonRow = NSStackView(views: [calibrateButton, clearButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 10

        calibrationStatusLabel.textColor = .secondaryLabelColor
        calibrationStatusLabel.font = .systemFont(ofSize: 11)

        let stack = NSStackView(views: [
            sectionTitle("Habit Monitor"),
            mouthEnabledButton,
            postureEnabledButton,
            mouthTitle,
            labeledRow("Sensitivity", valueLabel: mouthSensitivityLabel),
            mouthSensitivity,
            labeledRow("Alert delay", valueLabel: mouthDelayLabel),
            mouthDelay,
            NSTextField(wrappingLabelWithString: "Lower sensitivity catches smaller mouth openings. Readings are ignored when lips disagree (often a hand near the camera)."),
            postureTitle,
            labeledRow("Sensitivity", valueLabel: postureSensitivityLabel),
            postureSensitivity,
            labeledRow("Alert delay", valueLabel: postureDelayLabel),
            postureDelay,
            buttonRow,
            calibrationStatusLabel,
            NSTextField(wrappingLabelWithString: "Calibrate while sitting tall with relaxed shoulders. Sit far enough back that both shoulders are in frame. Higher posture sensitivity alerts sooner.")
        ])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false

        // Make wrapping labels fill width
        for view in stack.arrangedSubviews {
            if let field = view as? NSTextField, field.isEditable == false {
                field.preferredMaxLayoutWidth = 360
            }
        }

        let scroll = NSScrollView(frame: view.bounds)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.documentView = document

        view.addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor)
        ])

        updateLabels()
    }

    private func sectionTitle(_ text: String) -> NSTextField {
        let title = NSTextField(labelWithString: text)
        title.font = .boldSystemFont(ofSize: 15)
        return title
    }

    private func labeledRow(_ text: String, valueLabel: NSTextField) -> NSStackView {
        let label = NSTextField(labelWithString: text)
        let row = NSStackView(views: [label, NSView(), valueLabel])
        row.orientation = .horizontal
        return row
    }

    @objc private func mouthEnabledChanged(_ sender: NSButton) {
        monitor.mouthEnabled = sender.state == .on
    }

    @objc private func postureEnabledChanged(_ sender: NSButton) {
        monitor.postureEnabled = sender.state == .on
    }

    @objc private func mouthSensitivityChanged(_ sender: NSSlider) {
        monitor.mouthSensitivity = sender.doubleValue
        updateLabels()
    }

    @objc private func mouthDelayChanged(_ sender: NSSlider) {
        monitor.mouthAlertDelay = sender.doubleValue
        updateLabels()
    }

    @objc private func postureSensitivityChanged(_ sender: NSSlider) {
        monitor.postureSensitivity = sender.doubleValue
        updateLabels()
    }

    @objc private func postureDelayChanged(_ sender: NSSlider) {
        monitor.postureAlertDelay = sender.doubleValue
        updateLabels()
    }

    @objc private func calibrate() {
        monitor.beginCalibration()
        calibrationStatusLabel.stringValue = "Calibrating… sit tall for ~2 seconds."
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.updateLabels()
        }
    }

    @objc private func clearCalibration() {
        monitor.clearCalibration()
        updateLabels()
    }

    private func updateLabels() {
        mouthSensitivityLabel.stringValue = String(format: "%.2f", monitor.mouthSensitivity)
        mouthDelayLabel.stringValue = String(format: "%.1fs", monitor.mouthAlertDelay)
        postureSensitivityLabel.stringValue = String(format: "%.2f", monitor.postureSensitivity)
        postureDelayLabel.stringValue = String(format: "%.1fs", monitor.postureAlertDelay)

        if monitor.isCalibrated {
            calibrationStatusLabel.stringValue = "Calibration: saved. Recalibrate if you change chair height or camera angle."
            calibrationStatusLabel.textColor = .systemGreen
        } else {
            calibrationStatusLabel.stringValue = "Calibration: none. Posture alerts stay off until you calibrate."
            calibrationStatusLabel.textColor = .systemOrange
        }
    }
}
