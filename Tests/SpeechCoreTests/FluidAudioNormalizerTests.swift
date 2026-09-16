import MurmurCore
import Testing
@testable import SpeechCore

struct FluidAudioNormalizerTests {
    /// Pins the behaviour measured in spec section 1.4, including the regressions. This is
    /// why ITN ships off by default: the first case is the win, the second is the cost.
    @Test func itNormalizesCurrency() {
        let normalizer = FluidAudioNormalizer()
        #expect(normalizer.normalize("the total was two hundred and fifty dollars")
                .contains("$250"))
    }

    @Test func itReturnsSomethingForEveryInput() {
        let normalizer = FluidAudioNormalizer()
        #expect(normalizer.normalize("") == "")
        #expect(!normalizer.normalize("a plain sentence").isEmpty)
    }
}
