import Foundation

/// Which microphone a take records from.
///
/// Murmur never silently overrides the system input. Recording from a device the user did
/// not choose is harder to trust than recording badly, and the quality cost of a Bluetooth
/// microphone is made visible instead (spec section 10).
public enum InputDeviceSetting: Codable, Sendable, Equatable {
    case systemDefault
    /// Identified by UID: CoreAudio device IDs are not stable across reconnects.
    case specific(uid: String)
}
