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
        if case .refuse(let reason) = InjectionGuard.decide(context) {
            throw MurmurError.injectionRefused(reason: reason)
        }
        guard !text.isEmpty else { return }

        let source = CGEventSource(stateID: .combinedSessionState)
        let units = Array(text.utf16)
        var index = 0
        while index < units.count {
            let end = min(index + chunkSize, units.count)
            var buffer = Array(units[index..<end])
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
            index = end
            if index < units.count { usleep(interChunkDelay) }
        }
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
