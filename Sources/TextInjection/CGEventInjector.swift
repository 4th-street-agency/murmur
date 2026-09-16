import ApplicationServices
import Carbon.HIToolbox   // IsSecureEventInputEnabled lives here, not in ApplicationServices
import Cocoa
import Foundation
import MurmurCore

public struct CGEventInjector: TextInjector {
    private let chunkSize: Int
    private let interChunkDelay: useconds_t

    // chunkSize and interChunkDelay are unvalidated guesses, not measured values: the
    // injection spike (Task 4) was descoped, so these have not been exercised against a
    // real app yet. Task 12's manual acceptance run is the first real measurement; expect
    // to tune them there if text arrives garbled, truncated, or out of order.
    public init(chunkSize: Int = 20, interChunkDelay: useconds_t = 1500) {
        self.chunkSize = chunkSize
        self.interChunkDelay = interChunkDelay
    }

    public func inject(_ text: String, into context: InjectionContext) throws {
        if case .refuse(let refusal) = InjectionGuard.decide(context) {
            throw MurmurError.injectionRefused(reason: refusal.message)
        }
        guard !text.isEmpty else { return }

        let source = CGEventSource(stateID: .combinedSessionState)
        let batches = chunked(text)
        for (index, batch) in batches.enumerated() {
            var buffer = batch
            guard
                let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                let up   = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            else {
                throw MurmurError.injectionRefused(reason: "could not create keyboard events")
            }
            down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: &buffer)
            up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: &buffer)
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
            if index < batches.count - 1 { usleep(interChunkDelay) }
        }
    }

    /// Splits into batches of at most `chunkSize` UTF-16 units, never splitting a
    /// grapheme cluster.
    ///
    /// Slicing raw UTF-16 at fixed offsets cuts emoji in half. A surrogate pair that
    /// straddles a boundary arrives as two unpaired surrogates in separate key events
    /// and the cursor receives replacement characters. Measured with `chunkSize` 20:
    /// "aaaaaaaaaaaaaaaaaaa\u{1F389} done" was delivered as
    /// "aaaaaaaaaaaaaaaaaaa\u{FFFD}\u{FFFD} done", corrupting at every alignment where the
    /// emoji crossed a multiple of 20. A grapheme longer than `chunkSize` is sent whole
    /// rather than split.
    private func chunked(_ text: String) -> [[UniChar]] {
        var batches: [[UniChar]] = []
        var current: [UniChar] = []
        for character in text {
            let units = Array(String(character).utf16)
            if !current.isEmpty && current.count + units.count > chunkSize {
                batches.append(current)
                current = []
            }
            current.append(contentsOf: units)
        }
        if !current.isEmpty { batches.append(current) }
        return batches
    }

    /// Reads the live context. Kept separate from `inject` so the guard stays testable.
    public static func currentContext(blockedBundleIDs: Set<String>) -> InjectionContext {
        let app = NSWorkspace.shared.frontmostApplication
        return InjectionContext(
            secureInputEnabled: IsSecureEventInputEnabled(),
            focusedElementRole: focusedRole(),
            frontmostBundleID: app?.bundleIdentifier ?? "",
            blockedBundleIDs: blockedBundleIDs
        )
    }

    private static func focusedRole() -> String {
        let system = AXUIElementCreateSystemWide()
        var focused: AnyObject?
        guard AXUIElementCopyAttributeValue(
            system, kAXFocusedUIElementAttribute as CFString, &focused
        ) == .success, let element = focused else { return "" }

        var role: AnyObject?
        guard AXUIElementCopyAttributeValue(
            element as! AXUIElement, kAXRoleAttribute as CFString, &role
        ) == .success else { return "" }

        return role as? String ?? ""
    }
}
