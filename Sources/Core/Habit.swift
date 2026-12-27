import Foundation

enum Habit: String, CaseIterable, Codable, Identifiable {
    case slouching
    case headForward
    case mouthOpen
    case shoulders

    var id: String { rawValue }

    var title: String {
        switch self {
        case .slouching: return "Slouching"
        case .headForward: return "Head forward"
        case .mouthOpen: return "Mouth open"
        case .shoulders: return "Uneven or tense shoulders"
        }
    }

    var advice: String {
        switch self {
        case .slouching: return "Sit tall. Let the top of your head float up."
        case .headForward: return "Ease back from the screen, ears over shoulders."
        case .mouthOpen: return "Close your lips and breathe through your nose."
        case .shoulders: return "Drop and level your shoulders."
        }
    }

    var needsCalibration: Bool { self != .mouthOpen }

    var defaultDelay: TimeInterval {
        switch self {
        case .mouthOpen: return 10
        case .slouching, .headForward: return 20
        case .shoulders: return 30
        }
    }
}

enum Strictness: String, CaseIterable, Codable, Identifiable {
    case relaxed, balanced, strict

    var id: String { rawValue }

    /// Multiplies every tolerance: bigger means more deviation is allowed.
    var toleranceFactor: Double {
        switch self {
        case .relaxed: return 1.35
        case .balanced: return 1.0
        case .strict: return 0.75
        }
    }
}

struct HabitSettings: Codable, Equatable {
    static let maxLooseness = 2.0

    var isEnabled = true
    var strictness = Strictness.balanced
    var delay: TimeInterval
    /// Grows each time an alert is marked as a false alarm.
    var looseness = 1.0

    var toleranceFactor: Double { strictness.toleranceFactor * looseness }

    mutating func reportFalseAlarm() {
        looseness = min(looseness * 1.2, Self.maxLooseness)
    }
}
