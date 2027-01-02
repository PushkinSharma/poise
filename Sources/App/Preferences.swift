import Foundation

struct Preferences: Codable, Equatable {
    var habits: [Habit: HabitSettings] = EngineConfig().habits
    var standUp = StandUpSettings()
    var isMonitoring = true
    var quietDuringCalls = true
    var playsSound = true
    var cameraID: String?
    /// Seconds the camera rests between checks. Zero keeps it on.
    var checkInterval: TimeInterval = 30
    var collectsPostures = true
    /// One entry per screen, the main one first. Keyed by camera and picture size, so a docked setup and the laptop's own camera each keep their calibration.
    var baselines: [String: [Baseline]] = [:]

    // The first version stored loose keys with different meanings, so nothing is migrated from it.
    private static let key = "preferencesV2"

    init() {}

    /// Tolerates settings saved by earlier builds.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) {
            if let saved = try? values.decode(T.self, forKey: key) { value = saved }
        }
        read(.habits, &habits)
        read(.standUp, &standUp)
        read(.isMonitoring, &isMonitoring)
        read(.quietDuringCalls, &quietDuringCalls)
        read(.playsSound, &playsSound)
        read(.checkInterval, &checkInterval)
        read(.collectsPostures, &collectsPostures)
        read(.baselines, &baselines)
        cameraID = try? values.decode(String.self, forKey: .cameraID)
    }

    static func load() -> Preferences {
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode(Preferences.self, from: data) else { return Preferences() }
        return saved
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
