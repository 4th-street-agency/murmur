import FluidAudio
import Foundation
import MurmurCore

/// `TextNormalizing` backed by FluidAudio's NeMo-based normalizer.
///
/// Measured behaviour, which is why the Refinery leaves this off by default:
/// "two hundred and fifty dollars" becomes "$250", but "four th street agency" becomes
/// "4 th street agency" and a spoken phone number becomes "5551 234".
public struct FluidAudioNormalizer: TextNormalizing {
    private let normalizer = TextNormalizer()

    public init() {}

    public func normalize(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        // `isNativeAvailable` is false only when the package is resolved with the
        // NemoTextProcessing trait disabled, in which case every call is a no-op anyway.
        guard normalizer.isNativeAvailable else { return text }
        return normalizer.normalizeSentence(text)
    }
}
