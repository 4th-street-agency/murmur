import CoreAudio
import Foundation

/// The per-process audio state CoreAudio publishes, read for whichever direction is
/// wanted.
///
/// Shared by the two sensors in this module because the plumbing is the same for output
/// and input and only the selector differs. Kept out of both so the `Unmanaged<CFString>`
/// handling below, which took a try to get right, exists once.
enum AudioProcesses {
    /// Which processes have `selector` set, by bundle identifier.
    ///
    /// A process CoreAudio cannot name comes back as an empty string. Deciding what that
    /// means belongs to the caller: for output it is one more thing playing, for input it
    /// is a holder nobody can point at.
    static func bundleIDs(where selector: AudioObjectPropertySelector) -> Set<String> {
        Set(all().filter { flag(of: $0, selector) }.map(bundleID))
    }

    private static func all() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioObjectID>.size)
        else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr
        else { return [] }
        return ids
    }

    private static func flag(
        of object: AudioObjectID, _ selector: AudioObjectPropertySelector
    ) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
            && value != 0
    }

    private static func bundleID(_ object: AudioObjectID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        // CoreAudio hands back a +1 CFString here, so it is taken as an unmanaged
        // reference and released. Reading it into a `CFString?` compiles but forms a raw
        // pointer to a variable holding an object reference, which is not the contract.
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
              let value
        else { return "" }
        return value.takeRetainedValue() as String
    }
}
