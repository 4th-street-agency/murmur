import Foundation

public struct AudioSamples: Sendable, Equatable {
    public let values: [Float]
    public let sampleRate: Int

    public init(values: [Float], sampleRate: Int) {
        self.values = values
        self.sampleRate = sampleRate
    }

    public var duration: TimeInterval {
        guard sampleRate > 0 else { return 0 }
        return TimeInterval(values.count) / TimeInterval(sampleRate)
    }

    public var isEmpty: Bool { values.isEmpty }
}
