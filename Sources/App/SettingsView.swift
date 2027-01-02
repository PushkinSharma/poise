import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var monitor: Monitor
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Habits") {
                ForEach(Habit.allCases) { HabitSettingsRow(habit: $0, settings: binding(for: $0)) }
            }
            Section("Stand-up & stretch") {
                Toggle(isOn: $monitor.preferences.standUp.isEnabled) {
                    Text("Remind me to stand up and stretch")
                    Text("Tracks continuous time at your desk and resets after a minute away.")
                }
                if monitor.preferences.standUp.isEnabled {
                    Picker("Remind after", selection: $monitor.preferences.standUp.interval) {
                        Text("15 minutes").tag(15.0 * 60)
                        Text("20 minutes").tag(20.0 * 60)
                        Text("30 minutes").tag(30.0 * 60)
                        Text("45 minutes").tag(45.0 * 60)
                        Text("60 minutes").tag(60.0 * 60)
                    }
                }
            }
            Section("Alerts") {
                Toggle("Play a sound", isOn: $monitor.preferences.playsSound)
                Toggle(isOn: $monitor.preferences.quietDuringCalls) {
                    Text("Stay quiet during calls")
                    Text("Nothing is counted while any app uses the microphone.")
                }
            }
            Section("Battery") {
                Picker(selection: $monitor.preferences.checkInterval) {
                    Text("Every 15 seconds").tag(15.0)
                    Text("Every 30 seconds").tag(30.0)
                    Text("Every minute").tag(60.0)
                    Text("Every 2 minutes").tag(120.0)
                    Text("Always on").tag(0.0)
                } label: {
                    Text("Check my posture")
                    Text("The camera is off between checks. It stays on longer only when something looks wrong.")
                }
            }
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin))
                if let loginError { Text(loginError).foregroundStyle(.red) }
                Picker("Camera", selection: cameraSelection) {
                    ForEach(Camera.choices) { Text($0.name).tag($0.id) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 720)
    }

    private var cameraSelection: Binding<String> {
        Binding(
            get: { monitor.source?.cameraID ?? monitor.preferences.cameraID ?? Camera.choices.first?.id ?? "" },
            set: { monitor.selectCamera($0) }
        )
    }

    private func binding(for habit: Habit) -> Binding<HabitSettings> {
        Binding(
            get: { monitor.preferences.habits[habit] ?? HabitSettings(delay: habit.defaultDelay) },
            set: { monitor.preferences.habits[habit] = $0 }
        )
    }

    private func setOpensAtLogin(_ isOn: Bool) {
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct HabitSettingsRow: View {
    let habit: Habit
    @Binding var settings: HabitSettings

    var body: some View {
        Toggle(habit.title, isOn: $settings.isEnabled).font(.headline)
        if settings.isEnabled {
            Picker("Strictness", selection: $settings.strictness) {
                ForEach(Strictness.allCases) { Text($0.rawValue.capitalized).tag($0) }
            }
            .pickerStyle(.segmented)
            LabeledContent("Alert after") {
                Slider(value: $settings.delay, in: 5...60, step: 5).labelsHidden()
                Text("\(Int(settings.delay)) s").monospacedDigit().frame(width: 36, alignment: .trailing)
            }
            if settings.looseness > 1 {
                LabeledContent("Loosened \(Int(((settings.looseness - 1) * 100).rounded()))% by false alarms") {
                    Button("Reset") { settings.looseness = 1 }
                }
            }
        }
    }
}
