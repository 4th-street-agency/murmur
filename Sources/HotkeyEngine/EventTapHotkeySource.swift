import ApplicationServices
import Cocoa
import Foundation

/// Watches the keyboard and drives a HotkeyStateMachine.
/// All decisions live in the state machine; this type only observes and schedules.
public final class EventTapHotkeySource: @unchecked Sendable {
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var machine: HotkeyStateMachine
    private let key: HotkeyKey
    private let holdThreshold: TimeInterval
    private let onAction: @Sendable (HotkeyAction) -> Void
    private var wasKeyDown = false
    private var thresholdWorkItem: DispatchWorkItem?

    private static let escapeKeyCode: Int64 = 53

    public init(
        key: HotkeyKey = .default,
        holdThreshold: TimeInterval = 0.25,
        doubleTapWindow: TimeInterval = 0.3,
        onAction: @escaping @Sendable (HotkeyAction) -> Void
    ) {
        self.key = key
        self.holdThreshold = holdThreshold
        self.machine = HotkeyStateMachine(
            holdThreshold: holdThreshold, doubleTapWindow: doubleTapWindow
        )
        self.onAction = onAction
    }

    public static var hasAccessibilityPermission: Bool { AXIsProcessTrusted() }

    /// Prompts for Accessibility. The literal key string is deliberate: the documented
    /// constant `kAXTrustedCheckOptionPrompt` fails to compile under Swift 6 strict concurrency.
    @discardableResult
    public static func requestAccessibilityPermission() -> Bool {
        AXIsProcessTrustedWithOptions(
            ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
        )
    }

    public func start() throws {
        // `.keyUp` is needed for a plain-key binding: a modifier's release arrives as
        // `.flagsChanged`, but F5's does not. Without it, a plain key could begin a take
        // and never end one, so hold-and-commit would never fire for anything the
        // onboarding binder captured that is not a modifier.
        let mask = (1 << CGEventType.flagsChanged.rawValue)
                 | (1 << CGEventType.keyDown.rawValue)
                 | (1 << CGEventType.keyUp.rawValue)

        let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                Unmanaged<EventTapHotkeySource>.fromOpaque(refcon)
                    .takeUnretainedValue()
                    .handle(type: type, event: event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )

        guard let created else {
            throw NSError(domain: "Murmur.Hotkey", code: 1, userInfo: [
                NSLocalizedDescriptionKey:
                    "Could not create the keyboard tap. Accessibility permission is required."
            ])
        }

        tap = created
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
    }

    public func stop() {
        thresholdWorkItem?.cancel()
        thresholdWorkItem = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
    }

    private func handle(type: CGEventType, event: CGEvent) {
        // The system disables the tap if a callback runs long. Re-enable and carry on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }

        let now = Date()
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        if type == .keyDown {
            if keyCode == Self.escapeKeyCode {
                emit(machine.handle(.escapePressed))
                return
            }
            // Any other key going down is a potential chord partner.
            if !(key.kind == .plain && keyCode == key.keyCode) {
                emit(machine.handle(.otherKeyDown(at: now)))
                return
            }
            emit(machine.handle(.keyDown(at: now)))
            return
        }

        if type == .keyUp {
            // Only the bound plain key's release is interesting. A modifier's release
            // arrives as `.flagsChanged` and is handled below; every other key's release
            // is noise.
            if key.kind == .plain, keyCode == key.keyCode {
                emit(machine.handle(.keyUp(at: now)))
            }
            return
        }

        guard key.kind == .modifier, type == .flagsChanged else { return }

        let isDown = key.matches(flags: event.flags.rawValue)
        guard isDown != wasKeyDown else { return }
        wasKeyDown = isDown
        emit(machine.handle(isDown ? .keyDown(at: now) : .keyUp(at: now)))
    }

    private func emit(_ action: HotkeyAction) {
        switch action {
        case .none:
            return
        case .armThreshold:
            scheduleThreshold()
            // Forwarded as well as scheduled. Opening the microphone takes longer than the
            // wait itself, so the wait is the only free moment to do it in.
            onAction(action)
        case .abandon:
            thresholdWorkItem?.cancel()
            thresholdWorkItem = nil
            onAction(action)
        case .beginHold, .beginLatch, .commit, .cancel:
            thresholdWorkItem?.cancel()
            thresholdWorkItem = nil
            onAction(action)
        }
    }

    private func scheduleThreshold() {
        thresholdWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.emit(self.machine.handle(.thresholdElapsed(at: Date())))
        }
        thresholdWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + holdThreshold, execute: item)
    }
}
