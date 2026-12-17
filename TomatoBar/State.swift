import Foundation

enum SessionPhase: String, Codable, Equatable {
    case idle
    case focus
    case shortBreak
    case longBreak

    var isBreak: Bool {
        self == .shortBreak || self == .longBreak
    }

    var isActive: Bool {
        self != .idle
    }

    var displayName: String {
        switch self {
        case .idle:
            return "Idle"
        case .focus:
            return "Focus"
        case .shortBreak:
            return "Short Break"
        case .longBreak:
            return "Long Break"
        }
    }
}

enum SessionTransitionEvent: String, Codable {
    case start
    case stop
    case timerFinished
    case skipBreak
    case sleepOverrun
}
