import Foundation
import Testing
@testable import HotkeyEngine

@Test func defaultKeyIsLeftControl() {
    let key = HotkeyKey.default
    #expect(key.keyCode == 59)
    #expect(key.kind == .modifier)
    #expect(key.modifierMask == 0x40000)
    #expect(key.deviceMask == 0x1)
    #expect(key.displayName == "left Control")
}

@Test func leftAndRightVariantsOfTheSameModifierDifferOnlyBySideInfo() {
    #expect(HotkeyKey.leftCommand.modifierMask == HotkeyKey.rightCommand.modifierMask)
    #expect(HotkeyKey.leftCommand.keyCode != HotkeyKey.rightCommand.keyCode)
    #expect(HotkeyKey.leftCommand.deviceMask != HotkeyKey.rightCommand.deviceMask)
}

@Test func aModifierKeyMatchesFlagsCarryingItsDeviceBit() {
    let observed: UInt64 = 0x40000 | 0x100 | 0x1     // left Control held, plus baseline
    #expect(HotkeyKey.leftControl.matches(flags: observed))
}

@Test func aModifierKeyDoesNotMatchTheOtherSidesDeviceBit() {
    let rightControlHeld: UInt64 = 0x40000 | 0x100 | 0x2000
    #expect(!HotkeyKey.leftControl.matches(flags: rightControlHeld))
}

@Test func aModifierKeyDoesNotMatchWhenItsClassBitIsAbsent() {
    let leftShiftHeld: UInt64 = 0x20000 | 0x100 | 0x2
    #expect(!HotkeyKey.leftControl.matches(flags: leftShiftHeld))
}

@Test func anArbitraryCapturedPlainKeyCanBeBound() {
    let captured = HotkeyKey(keyCode: 96, kind: .plain, modifierMask: 0,
                             deviceMask: 0, displayName: "F5")
    #expect(captured.kind == .plain)
    #expect(captured.keyCode == 96)
}

@Test func plainKeysNeverMatchOnFlags() {
    let captured = HotkeyKey(keyCode: 96, kind: .plain, modifierMask: 0,
                             deviceMask: 0, displayName: "F5")
    #expect(!captured.matches(flags: 0x40000 | 0x100 | 0x1))
}

@Test func hotkeyKeySurvivesACodableRoundTrip() throws {
    let encoded = try JSONEncoder().encode(HotkeyKey.default)
    let decoded = try JSONDecoder().decode(HotkeyKey.self, from: encoded)
    #expect(decoded == HotkeyKey.default)
}
