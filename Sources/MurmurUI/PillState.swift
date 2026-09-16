import Foundation

public enum PillState: Sendable, Equatable {
    case hidden
    case listening
    case latched
    case transcribing
    case settled(text: String)
    /// `text` is the dictated words, kept so they can be copied out and pasted by hand
    /// when the injector refused to type them. Nil only when there is nothing to recover.
    case error(message: String, text: String?)

    public var showsWaveform: Bool {
        switch self {
        case .listening, .latched, .transcribing: return true
        default: return false
        }
    }
    public var showsCaptureDot: Bool {
        switch self { case .listening, .latched: return true; default: return false }
    }
    public var showsLatchControls: Bool {
        if case .latched = self { return true }; return false
    }
    /// What the pill renders. For an error that is the reason, not the words.
    public var displayText: String? {
        switch self {
        case .settled(let t):   return t
        case .error(let m, _):  return m
        default: return nil
        }
    }
    /// What the copy button puts on the clipboard. For an error that is the words,
    /// so a refused take can still be pasted by hand.
    public var copyableText: String? {
        switch self {
        case .settled(let t):   return t
        case .error(_, let t):  return t
        default: return nil
        }
    }
    public var isError: Bool { if case .error = self { return true }; return false }
}
