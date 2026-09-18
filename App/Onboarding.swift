import AVFoundation
import CalendarKit
import Dictation
import HotkeyEngine
import SwiftUI

/// First-run setup.
///
/// Every step detects whether it is already satisfied and shows a tick rather than asking
/// again, so quitting halfway and coming back does not mean starting over. Only the first
/// two steps matter for dictation to work at all; the rest can be skipped and picked up
/// later from Settings.
struct OnboardingSheet: View {
    @ObservedObject var settings: AppSettings
    let finish: () -> Void

    @State private var step = 0
    @State private var micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    @State private var calendarGranted = MeetingStore().access == .granted
    @State private var dictatedSample = ""
    /// Accessibility is granted outside the app, so it is polled rather than asked once.
    @State private var accessibilityGranted = EventTapHotkeySource.hasAccessibilityPermission

    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView { content.padding(28) }
                .frame(minHeight: 300)
            Divider()
            footer
        }
        .frame(width: 620, height: 520)
        .onReceive(poll) { _ in
            accessibilityGranted = EventTapHotkeySource.hasAccessibilityPermission
            micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform").font(.system(size: 16, weight: .semibold))
            Text("Set up Murmur").font(.system(size: 16, weight: .semibold))
            Spacer()
            Text("Step \(step + 1) of \(Self.stepCount)")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
    }

    @ViewBuilder private var content: some View {
        switch step {
        case 0: welcome
        case 1: microphone
        case 2: accessibility
        case 3: folder
        case 4: tryIt
        case 5: calendar
        default: done
        }
    }

    private var welcome: some View {
        Step(
            title: "Everything stays on this Mac",
            detail: """
            Murmur turns what you say into text, and takes notes in meetings. \
            The speech model runs here, on your machine. Nothing is uploaded, there is no \
            account, and every take is written to a plain Markdown file in a folder you pick.
            """
        ) {
            Label("No account, no server, no subscription", systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var microphone: some View {
        Step(
            title: "Microphone",
            detail: "Murmur listens only while you hold the dictation key, or while a note is recording.",
            state: micGranted ? .done : .required
        ) {
            if !micGranted {
                Button("Allow microphone") {
                    AVCaptureDevice.requestAccess(for: .audio) { granted in
                        Task { @MainActor in micGranted = granted }
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var accessibility: some View {
        Step(
            title: "Accessibility",
            detail: """
            Needed for two things: noticing when you hold the dictation key, and typing the \
            result where your cursor is. macOS will open its settings; turn Murmur on there.
            """,
            state: accessibilityGranted ? .done : .required
        ) {
            if !accessibilityGranted {
                Button("Open Accessibility settings") {
                    EventTapHotkeySource.requestAccessibilityPermission()
                }
                .buttonStyle(.borderedProminent)
                Text("This screen updates on its own once you have granted it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var folder: some View {
        Step(
            title: "Where your words go",
            detail: "One Markdown file per day for dictation, one file per note. Yours to read, edit, sync or delete.",
            state: .done
        ) {
            LabeledContent("Folder") {
                Text(settings.vaultRoot.path).lineLimit(1).truncationMode(.middle)
            }
            Button("Choose a different folder…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                panel.directoryURL = settings.vaultRoot
                panel.prompt = "Use this folder"
                if panel.runModal() == .OK, let url = panel.url { settings.vaultRoot = url }
            }
        }
    }

    private var tryIt: some View {
        Step(
            title: "Try it",
            detail: "Click in the box, hold Left Control, and say something. Let go and the words appear.",
            state: dictatedSample.isEmpty ? .optional : .done
        ) {
            TextField("Your words will land here", text: $dictatedSample, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...6)
            if !accessibilityGranted {
                Label("Accessibility is still off, so this will not work yet.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var calendar: some View {
        Step(
            title: "Calendar",
            detail: """
            Optional. Murmur reads the calendars already on this Mac, including a Google \
            account you have added to macOS Calendar, so a meeting note starts with the \
            right title and the right people. No password of yours is stored.
            """,
            state: calendarGranted ? .done : .optional
        ) {
            if !calendarGranted {
                Button("Connect calendar") {
                    Task { calendarGranted = await MeetingStore().requestAccess() == .granted }
                }
            }
        }
    }

    private var done: some View {
        Step(title: "Ready", detail: "Hold Left Control anywhere to dictate. Everything here can be changed in Settings.") {
            VStack(alignment: .leading, spacing: 6) {
                summaryRow("Microphone", micGranted)
                summaryRow("Accessibility", accessibilityGranted)
                summaryRow("Calendar", calendarGranted, optional: true)
            }
        }
    }

    private func summaryRow(_ title: String, _ on: Bool, optional: Bool = false) -> some View {
        Label {
            Text(on ? title : "\(title) (\(optional ? "skipped" : "not granted"))")
        } icon: {
            Image(systemName: on ? "checkmark.circle.fill" : (optional ? "minus.circle" : "exclamationmark.circle"))
                .foregroundStyle(on ? Color.green : (optional ? Color.secondary : Color.orange))
        }
        .font(.callout)
    }

    private var footer: some View {
        HStack {
            if step > 0 {
                Button("Back") { step -= 1 }
            }
            Spacer()
            // Never trapped: setup can be left at any point and finished from Settings.
            Button("Skip setup") { complete() }
                .buttonStyle(.link)
            Button(step >= Self.stepCount - 1 ? "Start using Murmur" : "Continue") {
                if step >= Self.stepCount - 1 { complete() } else { step += 1 }
            }
            .buttonStyle(.borderedProminent)
            .disabled(step == 1 && !micGranted)
        }
        .padding(16)
    }

    private static let stepCount = 7

    private func complete() {
        settings.document.hasCompletedSetup = true
        finish()
    }
}

/// One setup step, so every screen has the same shape.
private struct Step<Content: View>: View {
    enum State { case required, optional, done }

    let title: String
    let detail: String
    var state: State?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 22, weight: .semibold))
                if let state {
                    switch state {
                    case .done:
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    case .required:
                        Text("Required").font(.caption)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.18)))
                    case .optional:
                        Text("Optional").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Text(detail)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
