import Foundation
import UserNotifications

/// Posts nudges and routes their buttons back to the monitor.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    enum Response {
        case falseAlarm(Habit)
        case pause
        case recalibrate
        case tookBreak
        case snoozeBreak
    }

    private enum Action {
        static let falseAlarm = "falseAlarm", pause = "pause", recalibrate = "recalibrate"
        static let tookBreak = "tookBreak", snoozeBreak = "snoozeBreak"
    }

    private static let recalibrateID = "recalibrate"
    private static let standUpID = "standUp"

    /// Called on the main queue.
    var onResponse: ((Response) -> Void)?
    private var center: UNUserNotificationCenter { .current() }

    func setUp(completion: @escaping (Bool) -> Void) {
        center.delegate = self
        let falseAlarm = UNNotificationAction(identifier: Action.falseAlarm, title: "False Alarm")
        let pause = UNNotificationAction(identifier: Action.pause, title: "Pause 30 Minutes")
        let recalibrate = UNNotificationAction(identifier: Action.recalibrate, title: "Recalibrate", options: .foreground)
        let tookBreak = UNNotificationAction(identifier: Action.tookBreak, title: "Took a Break")
        let snoozeBreak = UNNotificationAction(identifier: Action.snoozeBreak, title: "Snooze 10 Minutes")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "habit", actions: [falseAlarm, pause], intentIdentifiers: []),
            UNNotificationCategory(identifier: "stuck", actions: [recalibrate, falseAlarm, pause], intentIdentifiers: []),
            UNNotificationCategory(identifier: "screen", actions: [recalibrate], intentIdentifiers: []),
            UNNotificationCategory(identifier: "standUp", actions: [tookBreak, snoozeBreak], intentIdentifiers: [])
        ])
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async { completion(granted) }
        }
    }

    func alert(_ habit: Habit, detail: String?, suggestRecalibration: Bool, sound: Bool) {
        let body = suggestRecalibration
            ? "\(habit.advice) If you're already sitting well, recalibrate."
            : habit.advice
        // One identifier per habit, so a newer nudge replaces the old one.
        post(habit.rawValue, detail ?? habit.title, body, suggestRecalibration ? "stuck" : "habit", sound: sound)
    }

    func screenMoved() {
        post(
            Self.recalibrateID, "Screen angle changed",
            "Posture alerts are off until you recalibrate or move the screen back.", "screen", sound: false
        )
    }

    func standUpReminder(minutes: Int, suggestion: String, sound: Bool) {
        let unit = minutes == 1 ? "minute" : "minutes"
        post(
            Self.standUpID, "Time to stand up and stretch",
            "You've been at your desk for \(minutes) \(unit). \(suggestion)", "standUp", sound: sound
        )
    }

    func clear(_ habit: Habit) {
        center.removeDeliveredNotifications(withIdentifiers: [habit.rawValue])
    }

    func clearRecalibrationHint() {
        center.removeDeliveredNotifications(withIdentifiers: [Self.recalibrateID])
    }

    func clearStandUp() {
        center.removeDeliveredNotifications(withIdentifiers: [Self.standUpID])
    }

    private func post(_ id: String, _ title: String, _ body: String, _ category: String, sound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = category
        if sound { content.sound = .default }
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let habit = Habit(rawValue: response.notification.request.identifier)
        DispatchQueue.main.async { [weak self] in
            switch response.actionIdentifier {
            case Action.falseAlarm: if let habit { self?.onResponse?(.falseAlarm(habit)) }
            case Action.pause: self?.onResponse?(.pause)
            case Action.recalibrate: self?.onResponse?(.recalibrate)
            case Action.tookBreak: self?.onResponse?(.tookBreak)
            case Action.snoozeBreak: self?.onResponse?(.snoozeBreak)
            default: break
            }
            completionHandler()
        }
    }
}
