import SwiftUI

struct WaveformView: View {
    let bars: [Float]

    private let barWidth: CGFloat = 3
    private let barSpacing: CGFloat = 3
    private let minHeightFraction: CGFloat = 0.14

    var body: some View {
        Canvas { context, size in
            let count = CGFloat(bars.count)
            let totalWidth = count * barWidth + (count - 1) * barSpacing
            var x = (size.width - totalWidth) / 2

            for bar in bars {
                let fraction = max(CGFloat(bar), minHeightFraction)
                let height = size.height * fraction
                let rect = CGRect(
                    x: x, y: (size.height - height) / 2,
                    width: barWidth, height: height
                )
                context.fill(
                    Path(roundedRect: rect, cornerRadius: barWidth / 2),
                    with: .color(.white)
                )
                x += barWidth + barSpacing
            }
        }
        .frame(width: 84, height: 22)
        .animation(.linear(duration: 0.05), value: bars)
    }
}
