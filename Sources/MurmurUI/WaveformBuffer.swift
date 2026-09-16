import Foundation

/// A fixed-width scrolling history of audio levels.
/// New samples enter at the end; the oldest falls off the front.
public struct WaveformBuffer: Sendable, Equatable {
    public private(set) var bars: [Float]

    public init(barCount: Int = 8) {
        bars = Array(repeating: 0, count: max(1, barCount))
    }

    public mutating func push(_ level: Float) {
        bars.removeFirst()
        bars.append(min(max(level, 0), 1))
    }

    public mutating func reset() {
        bars = Array(repeating: 0, count: bars.count)
    }
}
