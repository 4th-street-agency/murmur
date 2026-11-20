import AppKit

/// Where a take is put so it can be pasted by hand.
///
/// A protocol so the controller can be tested against a spy without touching the real
/// clipboard of whoever runs the tests.
@MainActor
public protocol Clipboarding: AnyObject {
    func put(_ text: String)
}

/// The system clipboard, behind a switch the user can turn off.
///
/// Murmur types by posting key presses. With nothing focused they land nowhere, and to
/// Murmur that looks exactly like success, so the words were gone once the pill hid. On the
/// clipboard they survive it: click where they belong and paste.
///
/// The switch is read on every take rather than once, so turning it off in Settings takes
/// effect on the next sentence without rebuilding dictation.
@MainActor
public final class SystemClipboard: Clipboarding {
    private let isEnabled: () -> Bool
    private let write: (String) -> Void

    public init(
        isEnabled: @escaping () -> Bool,
        write: @escaping (String) -> Void = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    ) {
        self.isEnabled = isEnabled
        self.write = write
    }

    public func put(_ text: String) {
        guard isEnabled() else { return }
        write(text)
    }
}
