import HotkeyEngine
import Testing
@testable import Dictation

@Suite("What dictation says it is doing")
struct DictationAvailabilityTests {
    private static let everyCase: [DictationAvailability] = [
        .starting,
        .needsAccessibility,
        .off,
        .listening(HotkeyKey.rightOption),
        .unavailable("Could not create the keyboard tap."),
    ]

    /// The property this type exists for. A dictation app that silently does nothing is
    /// indistinguishable from a broken one, so the menu has to state the real situation,
    /// and a switch that turns dictation off is a new way for the menu to be wrong about
    /// it. Being told to hold a key is a promise that holding it will do something, and
    /// only one state can keep that promise.
    @Test func onlyListeningTellsYouToHoldAKey() {
        for availability in Self.everyCase {
            let promises = availability.menuText.localizedStandardContains("hold")
            #expect(promises == availability.isListening,
                    "\(availability) says: \(availability.menuText)")
        }
    }

    @Test func everyStateSaysSomething() {
        for availability in Self.everyCase {
            #expect(!availability.menuText.isEmpty)
        }
    }

    /// Switched off reads as a choice, not as a fault. The same line carries both, and the
    /// difference between "off" and "broken" is the difference between looking for the
    /// switch and looking for a bug.
    @Test func beingOffDoesNotReadAsAFailure() {
        #expect(DictationAvailability.off.menuText == "Dictation is off")
        #expect(!DictationAvailability.off.isListening)
    }

    @Test func listeningNamesTheKeyYouHold() {
        #expect(DictationAvailability.listening(.rightOption).menuText
            == "Hold right Option to dictate")
    }

    /// The tap's own error, kept rather than replaced with something tidier. Swallowing it
    /// leaves a silently dead app, which is the worst failure this product has.
    @Test func beingUnavailableRepeatsWhyVerbatim() {
        let reason = "Accessibility permission is required."
        #expect(DictationAvailability.unavailable(reason).menuText.hasSuffix(reason))
    }
}
