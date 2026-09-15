import Foundation   // sin() and log10() live here; without this the file will not compile
import Testing
@testable import AudioCapture

@Test func silenceMetersAtZero() {
    #expect(AudioLevelMeter.level(of: Array(repeating: 0, count: 512)) == 0)
}

@Test func fullScaleToneMetersNearOne() {
    let tone = (0..<512).map { i in sin(Float(i) * 0.3) }
    let level = AudioLevelMeter.level(of: tone)
    #expect(level > 0.6)
    #expect(level <= 1.0)
}

@Test func louderAudioMetersHigherThanQuieter() {
    let quiet = (0..<512).map { i in sin(Float(i) * 0.3) * 0.1 }
    let loud  = (0..<512).map { i in sin(Float(i) * 0.3) * 0.9 }
    #expect(AudioLevelMeter.level(of: loud) > AudioLevelMeter.level(of: quiet))
}

@Test func emptyBufferMetersAtZero() {
    #expect(AudioLevelMeter.level(of: []) == 0)
}

@Test func levelIsAlwaysClampedToUnitRange() {
    let clipping = Array(repeating: Float(12.0), count: 256)
    let level = AudioLevelMeter.level(of: clipping)
    #expect(level >= 0 && level <= 1)
}
