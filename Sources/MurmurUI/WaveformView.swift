import SwiftUI

struct WaveformView: View {
    let bars: [Float]
    private let barWidth: CGFloat = 3
    private let barSpacing: CGFloat = 3
    private let minHeightFraction: CGFloat = 0.14
    var body: some View {
        Canvas { ctx, size in
            let count = CGFloat(bars.count)
            let total = count * barWidth + (count - 1) * barSpacing
            var x = (size.width - total) / 2
            for bar in bars {
                let h = size.height * max(CGFloat(bar), minHeightFraction)
                let r = CGRect(x: x, y: (size.height - h) / 2, width: barWidth, height: h)
                ctx.fill(Path(roundedRect: r, cornerRadius: barWidth / 2), with: .color(.white))
                x += barWidth + barSpacing
            }
        }
        .frame(width: 84, height: 22)
        // Smooths each new sample into place. Without it the bars snap between amplitudes
        // 60 times a second and the waveform reads as noise rather than a voice.
        .animation(.linear(duration: 0.05), value: bars)
    }
}
