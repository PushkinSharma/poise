import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let monitor = HabitMonitor()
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
        statusItem.button?.title = "Habits: Off"
        refreshMenu()
    }

    private func refreshMenu() {
        statusItem.button?.title = statusTitle()

        let menu = NSMenu()
        let toggleTitle = monitor.isRunning ? "Stop Monitoring" : "Start Monitoring"
        menu.addItem(NSMenuItem(title: toggleTitle, action: #selector(toggleMonitoring), keyEquivalent: ""))

        menu.addItem(.separator())

        let mouthItem = NSMenuItem(
            title: monitor.mouthEnabled ? "Mouth: On" : "Mouth: Off",
            action: #selector(toggleMouth),
            keyEquivalent: "m"
        )
        menu.addItem(mouthItem)

        let postureItem = NSMenuItem(
            title: monitor.postureEnabled ? "Posture: On" : "Posture: Off",
            action: #selector(togglePosture),
            keyEquivalent: "u"
        )
        menu.addItem(postureItem)

        let calibrateTitle = monitor.isCalibrated ? "Recalibrate Posture…" : "Calibrate Posture…"
        menu.addItem(NSMenuItem(title: calibrateTitle, action: #selector(calibratePosture), keyEquivalent: "c"))

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Settings...", action: #selector(showSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Detection Preview...", action: #selector(showPreview), keyEquivalent: "p"))
        menu.addItem(NSMenuItem(title: "Test Notification", action: #selector(testNotification), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        statusItem.menu = menu
    }

    private func statusTitle() -> String {
        guard monitor.isRunning else { return "Habits: Off" }

        var parts: [String] = []
        if monitor.mouthEnabled { parts.append("Mouth") }
        if monitor.postureEnabled {
            parts.append(monitor.isCalibrated ? "Posture" : "Posture?")
        }
        if parts.isEmpty { return "Habits: Idle" }
        return "Habits: " + parts.joined(separator: "+")
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    @objc private func toggleMonitoring() {
        monitor.isRunning ? monitor.stop() : monitor.start()
    }

    @objc private func toggleMouth() {
        monitor.mouthEnabled.toggle()
        refreshMenu()
    }

    @objc private func togglePosture() {
        monitor.postureEnabled.toggle()
        refreshMenu()
    }

    @objc private func calibratePosture() {
        if !monitor.isRunning {
            monitor.start()
        }
        monitor.beginCalibration()
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let viewController = SettingsViewController(monitor: monitor)
            let window = NSWindow(contentViewController: viewController)
            window.title = "Habit Monitor Settings"
            window.styleMask = [.titled, .closable]
            window.setContentSize(NSSize(width: 400, height: 520))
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
            window.title = "Habit Monitor Preview"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 560, height: 640))
            window.minSize = NSSize(width: 420, height: 480)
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
        Notifier.shared.send(
            title: "Habit Monitor",
            body: "This is what mouth and posture alerts will look like."
        )
    }

    @objc private func quit() {
        monitor.previewEnabled = false
        monitor.stop()
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
withExtendedLifetime(appDelegate) {
    app.run()
}
