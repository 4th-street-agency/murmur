import Testing
@testable import TextInjection

private func context(
    secureInput: Bool = false,
    focusedRole: String = "AXTextArea",
    bundleID: String = "com.apple.TextEdit",
    blocklist: Set<String> = []
) -> InjectionContext {
    InjectionContext(
        secureInputEnabled: secureInput,
        focusedElementRole: focusedRole,
        frontmostBundleID: bundleID,
        blockedBundleIDs: blocklist
    )
}

@Test func ordinaryTextFieldIsAllowed() {
    #expect(InjectionGuard.decide(context()) == .allow)
}

@Test func secureInputRefusesAndNamesTheCause() {
    let decision = InjectionGuard.decide(context(secureInput: true))
    #expect(decision == .refuse(reason: "secure input is enabled"))
}

@Test func secureTextFieldRoleIsRefused() {
    let decision = InjectionGuard.decide(context(focusedRole: "AXSecureTextField"))
    #expect(decision == .refuse(reason: "the focused field is a password field"))
}

@Test func blockedAppIsRefused() {
    let decision = InjectionGuard.decide(
        context(bundleID: "com.agilebits.onepassword7", blocklist: ["com.agilebits.onepassword7"])
    )
    #expect(decision == .refuse(reason: "dictation is switched off for this app"))
}

@Test func anAppNotOnTheBlocklistIsAllowed() {
    let decision = InjectionGuard.decide(
        context(bundleID: "com.apple.Safari", blocklist: ["com.agilebits.onepassword7"])
    )
    #expect(decision == .allow)
}

// Pins password-field over blocklist when secure input is false. Without this,
// swapping those two branches would leave every other test passing.
@Test func aPasswordFieldIsRefusedAsSuchEvenWhenTheAppIsAlsoBlocked() {
    let decision = InjectionGuard.decide(
        context(focusedRole: "AXSecureTextField", bundleID: "blocked.app",
                blocklist: ["blocked.app"])
    )
    #expect(decision == .refuse(reason: "the focused field is a password field"))
}

@Test func secureInputTakesPrecedenceOverEveryOtherReason() {
    let decision = InjectionGuard.decide(
        context(secureInput: true, focusedRole: "AXSecureTextField",
                bundleID: "blocked.app", blocklist: ["blocked.app"])
    )
    #expect(decision == .refuse(reason: "secure input is enabled"))
}
