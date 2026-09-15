import Foundation

/// A key captured from the keyboard and bound to dictation.
///
/// Stored as a value rather than an enum case so onboarding can bind whatever
/// the user presses. The named presets below are conveniences, not the whole set.
public struct HotkeyKey: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Equatable, Codable {
        /// Arrives as `.keyDown` / `.keyUp` with a keycode.
        case plain
        /// Arrives as `.flagsChanged`; identified by mask bits rather than key events.
        case modifier
    }

    public let keyCode: Int64
    public let kind: Kind
    /// The modifier class bit, e.g. `0x40000` for Control. Zero for plain keys.
    public let modifierMask: UInt64
    /// Apple's device-dependent bit identifying which side, e.g. `0x1` for left Control.
    /// Zero for plain keys.
    public let deviceMask: UInt64
    public let displayName: String

    public init(
        keyCode: Int64,
        kind: Kind,
        modifierMask: UInt64,
        deviceMask: UInt64,
        displayName: String
    ) {
        self.keyCode = keyCode
        self.kind = kind
        self.modifierMask = modifierMask
        self.deviceMask = deviceMask
        self.displayName = displayName
    }

    /// True when `flags` indicate this specific key is held.
    /// Both the class bit and the side bit must be present, so left and right
    /// variants of the same modifier never match each other.
    public func matches(flags: UInt64) -> Bool {
        guard kind == .modifier else { return false }
        return (flags & modifierMask) == modifierMask
            && (flags & deviceMask) == deviceMask
    }

    public static let leftControl  = HotkeyKey(keyCode: 59, kind: .modifier,
        modifierMask: 0x40000, deviceMask: 0x1,    displayName: "left Control")
    public static let rightControl = HotkeyKey(keyCode: 62, kind: .modifier,
        modifierMask: 0x40000, deviceMask: 0x2000, displayName: "right Control")
    public static let leftCommand  = HotkeyKey(keyCode: 55, kind: .modifier,
        modifierMask: 0x100000, deviceMask: 0x8,   displayName: "left Command")
    public static let rightCommand = HotkeyKey(keyCode: 54, kind: .modifier,
        modifierMask: 0x100000, deviceMask: 0x10,  displayName: "right Command")
    public static let leftOption   = HotkeyKey(keyCode: 58, kind: .modifier,
        modifierMask: 0x80000, deviceMask: 0x20,   displayName: "left Option")
    public static let rightOption  = HotkeyKey(keyCode: 61, kind: .modifier,
        modifierMask: 0x80000, deviceMask: 0x40,   displayName: "right Option")

    /// Spike 002: `fn` produces no events on this hardware and F13 does not exist on it.
    /// Left Control is the measured-viable default.
    public static let `default` = HotkeyKey.leftControl
}
