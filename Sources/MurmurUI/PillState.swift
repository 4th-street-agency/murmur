import Foundation

public enum PillState: Sendable, Equatable {
    case hidden
    case listening
    case latched
    case transcribing
    case settled(text: String)
    case error(message: String)

    public var showsWaveform: Bool {
        switch self {
        case .listening, .latched, .transcribing: return true
        case .hidden, .settled, .error:           return false
        }
    }

    public var showsCaptureDot: Bool {
        switch self {
        case .listening, .latched: return true
        default:                   return false
        }
    }

    public var showsLatchControls: Bool {
        if case .latched = self { return true }
        return false
    }

    public var copyableText: String? {
        switch self {
        case .settled(let text):    return text
        case .error(let message):   return message
        default:                    return nil
        }
    }
}
