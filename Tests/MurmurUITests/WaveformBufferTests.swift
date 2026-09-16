import Testing
@testable import MurmurUI

@Test func newBufferIsAllSilence() {
    let buffer = WaveformBuffer(barCount: 8)
    #expect(buffer.bars.count == 8)
    #expect(buffer.bars.allSatisfy { $0 == 0 })
}

@Test func pushedLevelLandsAtTheEnd() {
    var buffer = WaveformBuffer(barCount: 8)
    buffer.push(0.7)
    #expect(buffer.bars.last == 0.7)
    #expect(buffer.bars.first == 0)
}

@Test func historyScrollsOldestOut() {
    var buffer = WaveformBuffer(barCount: 3)
    buffer.push(0.1); buffer.push(0.2); buffer.push(0.3)
    #expect(buffer.bars == [0.1, 0.2, 0.3])
    buffer.push(0.4)
    #expect(buffer.bars == [0.2, 0.3, 0.4])
}

@Test func levelsAreClampedToUnitRange() {
    var buffer = WaveformBuffer(barCount: 2)
    buffer.push(4.2)
    buffer.push(-1.0)
    #expect(buffer.bars == [1.0, 0.0])
}

@Test func resetReturnsToSilence() {
    var buffer = WaveformBuffer(barCount: 4)
    buffer.push(0.9)
    buffer.reset()
    #expect(buffer.bars.allSatisfy { $0 == 0 })
}
