import Foundation

struct Flag: Codable, Identifiable {
    var id = UUID()
    var habit: Habit
    var title: String
    var startedAt: Date
    var endedAt: Date?
    var isFalseAlarm = false
}

/// What was flagged and when. Kept across launches, newest first.
final class FlagHistory: ObservableObject {
    private static let key = "flagHistory"
    private static let limit = 100

    @Published private(set) var flags: [Flag] {
        didSet {
            if let data = try? JSONEncoder().encode(flags) { UserDefaults.standard.set(data, forKey: Self.key) }
        }
    }
    /// Flags still going on in this run.
    @Published private(set) var ongoing: [Habit: Flag.ID] = [:]

    init() {
        flags = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([Flag].self, from: $0) } ?? []
    }

    func begin(_ habit: Habit, detail: String?) {
        // Reminders belong to the flag that is already open.
        guard ongoing[habit] == nil else { return }
        let flag = Flag(habit: habit, title: detail ?? habit.title, startedAt: Date())
        ongoing[habit] = flag.id
        flags = Array(([flag] + flags).prefix(Self.limit))
    }

    func end(_ habit: Habit) {
        guard let id = ongoing.removeValue(forKey: habit),
              let index = flags.firstIndex(where: { $0.id == id }) else { return }
        flags[index].endedAt = Date()
    }

    func markFalseAlarm(_ habit: Habit) {
        guard let index = flags.firstIndex(where: { $0.habit == habit }) else { return }
        flags[index].isFalseAlarm = true
    }

    func clear() {
        flags = []
        ongoing = [:]
    }
}
