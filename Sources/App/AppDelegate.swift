import AppKit
import Combine
import SwiftUI

extension Monitor {
    var statusText: String {
        switch state {
        case .off: return "Monitoring is off"
        case .starting: return "Starting camera…"
        case .paused(let until): return "Paused until \(until.formatted(date: .omitted, time: .shortened))"
        case .failed(let reason): return reason
        case .cameraDenied: return "Camera access is off"
        case .running:
            if let problem = output.problem { return problem }
            if !badHabits.isEmpty { return badHabits.map(\.title).joined(separator: ", ") }
            return isCalibrated ? "Looking good" : "Posture needs calibration"
        }
    }

    var symbolName: String {
        switch state {
        case .off, .starting, .paused: return "pause.circle"
        case .failed, .cameraDenied: return "exclamationmark.triangle"
        case .running:
            if !badHabits.isEmpty { return "exclamationmark.circle.fill" }
            return isCalibrated ? "figure.mind.and.body" : "questionmark.circle"
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let monitor = Monitor()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var liveWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var posturesWindow: NSWindow?
    private var trendWindow: NSWindow?
    private var subscription: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()
        // objectWillChange fires before the change, so read the new state on the next pass.
        subscription = monitor.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateIcon() }

        monitor.onRecalibrateRequested = { [weak self] in self?.recalibrate() }
        monitor.launch()
        if monitor.preferences.baselines.isEmpty { showLive() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showLive()
        return false
    }

    private func updateIcon() {
        guard let button = statusItem.button, button.toolTip != monitor.statusText || button.image == nil else { return }
        button.image = NSImage(systemSymbolName: monitor.symbolName, accessibilityDescription: monitor.statusText)
        button.contentTintColor = monitor.badHabits.isEmpty ? nil : .systemOrange
        button.toolTip = monitor.statusText
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(NSMenuItem(title: monitor.statusText, action: nil, keyEquivalent: ""))
        if monitor.state == .cameraDenied {
            add("Open Camera Settings…", #selector(openCameraSettings), to: menu)
        }
        if !monitor.notificationsAllowed {
            add("Notifications Are Off. Open Settings…", #selector(openNotificationSettings), to: menu)
        }
        if monitor.state == .running, monitor.preferences.standUp.isEnabled, let standUp = monitor.output.standUp {
            if standUp.isDue {
                let mins = max(1, Int((standUp.sittingTime / 60).rounded()))
                menu.addItem(.separator())
                menu.addItem(NSMenuItem(title: "Break due (\(mins) min at desk)", action: nil, keyEquivalent: ""))
                add("Mark Break Taken", #selector(acknowledgeBreak), to: menu)
                add("Snooze Break for 10 Minutes", #selector(snoozeBreak), to: menu)
            } else if standUp.sittingTime >= 60 {
                let sat = Int(standUp.sittingTime / 60)
                let target = max(1, Int((standUp.interval / 60).rounded()))
                menu.addItem(.separator())
                menu.addItem(NSMenuItem(title: "At desk: \(sat) of \(target) min", action: nil, keyEquivalent: ""))
                add("Reset Break Timer", #selector(acknowledgeBreak), to: menu)
            }
        }
        menu.addItem(.separator())

        switch monitor.state {
        case .off:
            add("Start Monitoring", #selector(startMonitoring), to: menu)
        case .paused:
            add("Resume Now", #selector(resume), to: menu)
            add("Turn Off", #selector(stopMonitoring), to: menu)
        default:
            add("Pause for 30 Minutes", #selector(pause(_:)), to: menu).tag = 30
            add("Pause for 2 Hours", #selector(pause(_:)), to: menu).tag = 120
            add("Turn Off", #selector(stopMonitoring), to: menu)
        }
        menu.addItem(.separator())
        add("Live View…", #selector(showLive), to: menu)
        let unanswered = monitor.postures.unanswered.count
        add(unanswered > 0 ? "My Postures (\(unanswered) to Review)…" : "My Postures…", #selector(showPostures), to: menu)
        add("Mouth Trend…", #selector(showTrend), to: menu)
        add(monitor.isCalibrated ? "Recalibrate…" : "Calibrate…", #selector(recalibrate), to: menu)
        add("Settings…", #selector(showSettings), key: ",", to: menu)
        menu.addItem(.separator())
        add("Quit Poise", #selector(quit), key: "q", to: menu)
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, key: String = "", to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func startMonitoring() { monitor.setMonitoring(true) }
    @objc private func stopMonitoring() { monitor.setMonitoring(false) }
    @objc private func resume() { monitor.resume() }
    @objc private func pause(_ sender: NSMenuItem) { monitor.pause(for: TimeInterval(sender.tag * 60)) }
    @objc private func acknowledgeBreak() { monitor.acknowledgeStandUpBreak() }
    @objc private func snoozeBreak() { monitor.snoozeStandUpBreak() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func recalibrate() {
        showLive()
        monitor.startCalibration()
    }

    @objc private func openCameraSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
    }

    @objc private func openNotificationSettings() {
        open("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
    }

    private func open(_ link: String) {
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    // MARK: - Windows

    @objc private func showLive() {
        let window = liveWindow ?? makeWindow("Poise", LiveView(monitor: monitor))
        liveWindow = window
        monitor.setLiveViewOpen(true)
        present(window)
    }

    @objc private func showPostures() {
        let window = posturesWindow
            ?? makeWindow("My Postures", PosturesView(monitor: monitor, store: monitor.postures))
        posturesWindow = window
        present(window)
    }

    @objc private func showTrend() {
        let window = trendWindow ?? makeWindow("Mouth Trend", MouthTrendView(log: monitor.mouthLog))
        trendWindow = window
        present(window)
    }

    @objc private func showSettings() {
        let window = settingsWindow ?? makeWindow("Poise Settings", SettingsView(monitor: monitor))
        settingsWindow = window
        present(window)
    }

    private func makeWindow(_ title: String, _ view: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    private func present(_ window: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Drop closed windows so SwiftUI stops redrawing the camera view in the background.
    func windowWillClose(_ notification: Notification) {
        let window = notification.object as? NSWindow
        if window === liveWindow {
            liveWindow = nil
            monitor.setLiveViewOpen(false)
            monitor.cancelCalibration()
        }
        if window === settingsWindow { settingsWindow = nil }
        if window === trendWindow { trendWindow = nil }
        if window === posturesWindow {
            posturesWindow = nil
            monitor.cancelCapture()
        }
    }
}
