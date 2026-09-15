import Foundation

/// Converts a buffer of PCM samples into a 0...1 level for the waveform.
/// Pure and synchronous so it can be unit tested without any audio hardware.
public enum AudioLevelMeter {
    /// Anything at or below this dBFS reads as silence.
    public static let floorDB: Float = -60

    public static func level(of samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumOfSquares = samples.reduce(Float(0)) { $0 + $1 * $1 }
        let rms = (sumOfSquares / Float(samples.count)).squareRoot()
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        let normalized = (db - floorDB) / -floorDB
        return min(max(normalized, 0), 1)
    }
}
