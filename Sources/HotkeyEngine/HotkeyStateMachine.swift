import Foundation

public enum HotkeyInput: Sendable, Equatable {
    case keyDown(at: Date)
    case keyUp(at: Date)
    /// Any key other than the bound one went down. Signals a chord.
    case otherKeyDown(at: Date)
    /// The shell's scheduled threshold fired. Only meaningful while a press is pending.
    case thresholdElapsed(at: Date)
    case escapePressed
}

public enum HotkeyAction: Sendable, Equatable {
    case none
    /// Schedule a `.thresholdElapsed` input after the hold threshold.
    case armThreshold
    /// A press that was being waited on turned out not to be a hold: it was a tap, part of
    /// a chord, or escaped. Anything started in anticipation has to be thrown away.
    case abandon
    case beginHold
    case beginLatch
    case commit
    case cancel
}

/// Turns raw key transitions into dictation intent.
///
/// Pure and deterministic: time arrives as a parameter, never read from a clock,
/// and nothing is scheduled here. The shell schedules `.thresholdElapsed` when
/// told to by `.armThreshold`.
///
/// The threshold exists because the default key is a modifier that is also used in
/// chords. Without it, every `Ctrl-C` would start a dictation take.
public struct HotkeyStateMachine: Sendable {
    private enum State: Sendable {
        case idle
        /// Key is down but the threshold has not fired yet. Could still turn out to be a chord.
        case pending
        /// Threshold passed with no other key. Capturing.
        case holding
        /// Microphone latched open by a double tap.
        case latched
        /// A chord was detected. Wait for the key to come back up, doing nothing.
        case abandoned
    }

    private var state: State = .idle
    private var lastReleaseAt: Date?
    private let holdThreshold: TimeInterval
    private let doubleTapWindow: TimeInterval

    public init(holdThreshold: TimeInterval = 0.25, doubleTapWindow: TimeInterval = 0.3) {
        self.holdThreshold = holdThreshold
        self.doubleTapWindow = doubleTapWindow
    }

    public mutating func handle(_ input: HotkeyInput) -> HotkeyAction {
        switch (state, input) {

        case (.idle, .keyDown(let now)):
            if let last = lastReleaseAt, now.timeIntervalSince(last) <= doubleTapWindow {
                state = .latched
                lastReleaseAt = nil
                return .beginLatch
            }
            state = .pending
            return .armThreshold

        case (.pending, .thresholdElapsed):
            state = .holding
            return .beginHold

        case (.pending, .otherKeyDown):
            state = .abandoned
            return .abandon

        case (.pending, .keyUp(let now)):
            state = .idle
            lastReleaseAt = now
            return .abandon

        case (.pending, .escapePressed):
            state = .abandoned
            return .abandon

        case (.abandoned, .keyUp):
            state = .idle
            lastReleaseAt = nil
            return .none

        case (.holding, .keyUp(let now)):
            state = .idle
            lastReleaseAt = now
            return .commit

        case (.holding, .escapePressed), (.latched, .escapePressed):
            state = .idle
            lastReleaseAt = nil
            return .cancel

        case (.latched, .keyDown):
            state = .idle
            lastReleaseAt = nil
            return .commit

        default:
            return .none
        }
    }
}
