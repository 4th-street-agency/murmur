import HotkeyEngine
import MurmurUI
import SwiftUI

/// A miniature of the one thing Murmur does: hold a key, speak, and the words land where
/// you were typing.
///
/// Setup used to describe this in a paragraph. A paragraph about a gesture is the slowest
/// way to learn one, and the step that teaches it is the first screen anyone sees.
///
/// Built to stageshow's rules, translated to SwiftUI because its kit is React:
///
/// - **Real words only where the story is.** The dictated sentence and the key are the
///   only text. The rest of the thread is placeholder bars, because a screen full of real
///   messages is a screen to read instead of a thing to watch.
/// - **The product's own parts.** The pill is Murmur's `PillView`, not a picture of it,
///   so what is shown is exactly what appears on screen later.
/// - **A crop, not a box.** The window runs off the right and bottom of the stage, and the
///   keycap sits across its left edge, rather than a whole window floating in a frame.
/// - **Every motion has a cause, including the reset.** The message is sent, a reply
///   arrives, and the thread is back where it began. Nothing rewinds on its own.
/// - **A poster that tells it alone.** With Reduce Motion on, the scene holds on the
///   result: the words in the field and the pill showing what it heard.
struct SetupDemo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Where the scene has got to.
    private enum Beat: Equatable {
        case waiting
        case listening
        case transcribing
        case landed
    }

    /// One line in the thread. Only the newest of the user's own carries words.
    private struct Message: Identifiable, Equatable {
        let id: Int
        let outgoing: Bool
        /// Placeholder widths, as fractions of the bubble's maximum.
        var lines: [CGFloat] = []
        /// Real words, for the one message the story is about. The sentence moves from the
        /// field into the thread as itself, rather than turning into bars on the way.
        var text: String?
    }

    static let sentence = "Thanks, that works for me. Let's pick it up Thursday."

    /// How much of the window's width the stage shows at setup's width. Only filler, the
    /// title bar and the reply field, may run past it.
    private static let visibleWidth: CGFloat = 520

    @State private var beat: Beat = .waiting
    @State private var keyDown = false
    @State private var typed = 0
    @State private var messages: [Message] = [
        Message(id: 0, outgoing: false, lines: [0.92, 0.55]),
        Message(id: 1, outgoing: true, lines: [0.6]),
        Message(id: 2, outgoing: false, lines: [0.78]),
    ]
    @State private var nextID = 3

    var body: some View {
        stage
            .task(id: reduceMotion) {
                guard !reduceMotion else { return showPoster() }
                await play()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "An example of dictating: holding the \(HotkeyKey.default.displayName) key, "
                    + "speaking, and the words appearing in a message.")
    }

    // MARK: - The frame

    private var stage: some View {
        // Overlays on a fixed ground rather than a ZStack. A ZStack takes the size of its
        // largest child, so a window built wider than the stage widened the stage instead
        // of running off its edge, and every offset below was measured from the wrong
        // place. An overlay never changes the size of what it sits on.
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 244)
            // Wider than the stage, so it runs off the right edge and the bottom rather
            // than floating with air on four sides.
            .overlay(alignment: .topLeading) {
                window
                    .frame(width: 640, height: 280, alignment: .topLeading)
                    .offset(x: 44, y: 18)
            }
            // Under the field, in the window's empty foot, the way the real pill sits low
            // on the screen beneath whatever is being typed into.
            .overlay(alignment: .top) {
                pill.offset(x: 30, y: 194)
            }
            // Below the field and across the window's left edge, where there is only
            // filler to cover. Over the field it hid the first word of the sentence.
            .overlay(alignment: .topLeading) {
                keycap.offset(x: 12, y: 182)
            }
            .background(Theme.canvas)
            .clipShape(RoundedRectangle(cornerRadius: Theme.groupRadius))
    }

    private var window: some View {
        VStack(spacing: 0) {
            // Title bar: the three controls and a placeholder title, nothing more.
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(Color.primary.opacity(0.14)).frame(width: 8, height: 8)
                }
                Spacer().frame(width: 18)
                Bar(width: 84, opacity: 0.16)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            Rectangle().fill(Theme.hairline).frame(height: 1)

            // Held to the part of the window the stage shows. The window runs off the right
            // edge, and the user's own messages sit at the thread's right, so without this
            // the sentence was cut off at the moment it was sent.
            thread
                .frame(width: Self.visibleWidth, height: 92, alignment: .bottom)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()

            compose
                .padding(.horizontal, 14)
                .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
        .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
    }

    private var thread: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(messages) { message in
                bubble(message)
                    .frame(maxWidth: .infinity, alignment: message.outgoing ? .trailing : .leading)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    private func bubble(_ message: Message) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let text = message.text {
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.card)
                    .frame(maxWidth: 200, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(message.lines.enumerated()), id: \.offset) { _, fraction in
                Bar(width: 190 * fraction, opacity: message.outgoing ? 0.30 : 0.14,
                    tint: message.outgoing ? Color.white : Color.primary)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(message.outgoing ? Color.primary.opacity(0.82) : Theme.inset))
    }

    /// The reply field, where the words land.
    private var compose: some View {
        HStack(spacing: 0) {
            Text(String(Self.sentence.prefix(typed)))
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .fixedSize()
            Rectangle()
                .fill(Color.accentColor)
                .frame(width: 1.5, height: 14)
                .opacity(beat == .landed ? 0 : 1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(beat == .waiting ? Theme.hairline : Color.accentColor.opacity(0.45)))
        .animation(.easeOut(duration: 0.2), value: beat)
    }

    /// The key being held, across the window's left edge.
    private var keycap: some View {
        let name = HotkeyKey.default.displayName
            .replacingOccurrences(of: "left ", with: "")
            .replacingOccurrences(of: "right ", with: "")
            .lowercased()
        // Laid out as the key is: the symbol in the top corner, the word along the foot.
        return VStack(alignment: .leading, spacing: 0) {
            Text("\u{2303}").font(.system(size: 11, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .trailing)
            Spacer(minLength: 0)
            Text(name).font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(.primary.opacity(0.75))
        .padding(8)
        .frame(width: 68, height: 54)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Theme.card)
                .shadow(color: .black.opacity(keyDown ? 0.10 : 0.22), radius: keyDown ? 1 : 0, y: keyDown ? 1 : 3))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.hairline))
        .offset(y: keyDown ? 2 : 0)
        .animation(.easeOut(duration: 0.12), value: keyDown)
    }

    private var pill: some View {
        TimelineView(.animation(paused: beat != .listening)) { context in
            PillView(state: pillState, bars: Self.bars(at: context.date))
        }
        .opacity(beat == .waiting ? 0 : 1)
        .scaleEffect(beat == .waiting ? 0.92 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: beat)
    }

    private var pillState: PillState {
        switch beat {
        case .waiting, .listening: .listening
        case .transcribing: .transcribing
        case .landed: .settled(text: Self.sentence)
        }
    }

    /// A voice-like waveform: a few slow swells with a faster flutter on top.
    private static func bars(at date: Date) -> [Float] {
        let t = date.timeIntervalSinceReferenceDate
        return (0..<24).map { index in
            let i = Double(index)
            let swell = 0.5 + 0.5 * sin(t * 2.1 + i * 0.45)
            let flutter = 0.5 + 0.5 * sin(t * 9.0 + i * 1.7)
            return Float(0.18 + 0.62 * swell * (0.55 + 0.45 * flutter))
        }
    }

    // MARK: - The story

    private func showPoster() {
        beat = .landed
        keyDown = false
        typed = Self.sentence.count
    }

    /// One pass, repeated: hold, speak, release, land, send, reply.
    private func play() async {
        while !Task.isCancelled {
            beat = .waiting
            typed = 0
            await pause(1.1)

            keyDown = true
            beat = .listening
            await pause(2.6)

            keyDown = false
            beat = .transcribing
            await pause(0.8)

            beat = .landed
            // Typed in, as the injector does, rather than appearing whole.
            for count in 1...Self.sentence.count {
                typed = count
                try? await Task.sleep(for: .milliseconds(14))
                if Task.isCancelled { return }
            }
            // The payoff, held long enough to read.
            await pause(3.2)

            // Sent: the words leave the field and join the thread, which is why the field
            // is empty again. Older messages scroll off the top.
            withAnimation(.easeOut(duration: 0.35)) {
                typed = 0
                beat = .waiting
                messages.append(Message(id: nextID, outgoing: true, text: Self.sentence))
                nextID += 1
            }
            await pause(1.3)

            // A reply arrives, and the thread is the shape it began in.
            withAnimation(.easeOut(duration: 0.35)) {
                messages.append(Message(id: nextID, outgoing: false, lines: [0.7]))
                nextID += 1
                if messages.count > 3 { messages.removeFirst(messages.count - 3) }
            }
            await pause(1.2)
        }
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}

/// A placeholder line: where words would be, without words to read.
private struct Bar: View {
    let width: CGFloat
    var opacity: Double = 0.14
    var tint: Color = .primary

    var body: some View {
        Capsule().fill(tint.opacity(opacity)).frame(width: width, height: 6)
    }
}
