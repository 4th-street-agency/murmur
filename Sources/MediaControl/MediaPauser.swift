import AppKit
import Foundation

/// Sends the system-wide play/pause key.
public protocol MediaKeySending: Sendable {
    func sendPlayPause()
}

/// Pauses whatever is playing for the duration of a take, and puts it back.
@MainActor
public protocol MediaPausing: AnyObject, Sendable {
    func pauseForCapture()
    func resumeAfterCapture()
}

/// Posts `NX_KEYTYPE_PLAY` the way the keyboard does.
///
/// Delivery requires the posting process to be trusted for Accessibility. Murmur already
/// is, since the hotkey tap needs it; a process that is not trusted has the event dropped
/// silently, with no error to observe.
public struct SystemMediaKeySender: MediaKeySending {
    private static let playKey: Int32 = 16

    public init() {}

    public func sendPlayPause() {
        MainActor.assumeIsolated {
            for isDown in [true, false] {
                let data1 = Int((Self.playKey << 16) | ((isDown ? 0x0a : 0x0b) << 8))
                guard let event = NSEvent.otherEvent(
                    with: .systemDefined,
                    location: .zero,
                    modifierFlags: NSEvent.ModifierFlags(rawValue: isDown ? 0xa00 : 0xb00),
                    timestamp: 0,
                    windowNumber: 0,
                    context: nil,
                    subtype: 8,
                    data1: data1,
                    data2: -1
                ) else { return }
                event.cgEvent?.post(tap: .cghidEventTap)
            }
        }
    }
}

/// Pauses media while a take is being captured.
///
/// The play/pause key is a toggle, not a "pause" command, and nothing on macOS will tell
/// an unentitled app whether media is playing with complete certainty. The safety property
/// here is therefore not perfect detection but **balanced toggles**: a resume is sent if
/// and only if a pause was sent, exactly once each. If the sensor is ever wrong and a
/// toggle starts something instead of stopping it, the matching toggle stops it again, so
/// the system always ends a take in the state it began it.
@MainActor
public final class SystemMediaPauser: MediaPausing {
    private let sensor: any PlaybackSensing
    private let keys: any MediaKeySending
    private let isEnabled: @MainActor () -> Bool

    /// Whether this take sent a pause toggle that still owes a resume toggle.
    private var owesResume = false

    public init(
        sensor: any PlaybackSensing = CoreAudioPlaybackSensor(),
        keys: any MediaKeySending = SystemMediaKeySender(),
        isEnabled: @escaping @MainActor () -> Bool
    ) {
        self.sensor = sensor
        self.keys = keys
        self.isEnabled = isEnabled
    }

    public func pauseForCapture() {
        // Never toggle twice for one take: that would pause and immediately unpause, and
        // leave the resume owing a toggle that puts music back on after the take.
        guard !owesResume, isEnabled() else { return }
        guard !sensor.bundleIDsPlayingOutput().isEmpty else { return }
        owesResume = true
        keys.sendPlayPause()
    }

    public func resumeAfterCapture() {
        // Deliberately not gated on `isEnabled`. Turning the setting off mid-take must not
        // strand paused music: the debt is owed by the toggle already sent, not by the
        // setting's current value.
        guard owesResume else { return }
        owesResume = false
        keys.sendPlayPause()
    }
}
