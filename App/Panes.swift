import AudioCapture
import Dictation
import HotkeyEngine
import MurmurCore
import Refinery
import Vault
import SwiftUI
import UserNotifications

/// A pane's content. The sheet it sits on is drawn once, by the window.
struct PaneCanvas<Content: View>: View {
    @ViewBuilder let content: () -> Content
    /// Measured rather than assumed: 36pt of padding each side is most of a narrow window.
    @State private var width: CGFloat = 0

    private var inset: CGFloat { width > 0 && width < 460 ? 16 : 36 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content() }
                .padding(inset)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

// MARK: - Dictation statistics

struct DictationPane: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var delegate: AppDelegate
    @State private var stats = DictationStats()

    var body: some View {
        PaneCanvas {
            PaneHeader(title: "Dictation")

            if stats.isEmpty {
                Text("Nothing dictated yet. Hold \(HotkeyKey.default.displayName) anywhere and speak, and what you say will show up here.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                headline
                if !stats.days.isEmpty { activity }
                HStack(alignment: .top, spacing: 18) {
                    ranked("What you talk about", stats.topWords, unit: "times")
                        .frame(maxWidth: .infinity)
                    ranked("Where you dictate", stats.topApps, unit: "takes")
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .task { reload() }
        .onChange(of: settings.vaultRoot) { _, _ in reload() }
    }

    private func reload() {
        stats = DictationStatsReader.stats(root: settings.vaultRoot)
    }

    private var headline: some View {
        HStack(alignment: .top, spacing: 12) {
            Metric(value: stats.totalWords.formatted(), label: "words")
            Metric(value: stats.totalTakes.formatted(), label: "takes")
            Metric(value: stats.averageWordsPerTake.formatted(), label: "words a take")
            Metric(
                value: stats.wordsPerMinute.map { $0.formatted() } ?? "—",
                label: "words a minute",
                // Said rather than hidden: takes recorded before Murmur measured how long
                // they were held cannot contribute, and a number whose basis is unstated
                // invites more trust than it has earned.
                footnote: stats.wordsPerMinute == nil
                    ? "no timed takes yet"
                    : "over \(stats.timedTakes) timed \(stats.timedTakes == 1 ? "take" : "takes")"
            )
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var activity: some View {
        let busiest = max(stats.days.map(\.words).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last 30 days").font(.system(size: 14, weight: .semibold))
                Spacer()
                // The scale, stated. Bars whose tallest value is unknown can only be read
                // against each other, which turns a quiet month and a busy one into the
                // same picture.
                Text("busiest day \(busiest.formatted()) words")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(stats.days) { day in
                        // A quiet day keeps a visible sliver rather than vanishing, so the
                        // gaps read as days with nothing in them rather than as missing
                        // data.
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.accentColor.opacity(day.words == 0 ? 0.14 : 0.75))
                            .frame(height: day.words == 0
                                   ? 2
                                   : max(3, CGFloat(day.words) / CGFloat(busiest) * 96))
                            .help(tooltip(for: day))
                    }
                }
                .frame(height: 96, alignment: .bottom)

                // The baseline the bars stand on, so a short bar is short rather than
                // floating.
                Rectangle().fill(Theme.hairline).frame(height: 1).padding(.top, 5)

                HStack(spacing: 0) {
                    ForEach(Array(stats.days.enumerated()), id: \.element.id) { index, day in
                        // A label under every day would be unreadable at this width, so
                        // only the Mondays are marked, plus today at the end.
                        Text(label(for: day, index: index))
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.top, 4)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: Theme.groupRadius).fill(Theme.inset))
        }
    }

    private func label(for day: DictationStats.Day, index: Int) -> String {
        if index == stats.days.count - 1 { return "today" }
        let weekday = Calendar.current.component(.weekday, from: day.date)
        // 2 is Monday. One mark a week keeps the axis readable at thirty columns.
        guard weekday == 2 else { return " " }
        return day.date.formatted(.dateTime.month(.abbreviated).day())
    }

    private func tooltip(for day: DictationStats.Day) -> String {
        let date = day.date.formatted(.dateTime.weekday(.abbreviated).month().day())
        guard day.words > 0 else { return "\(date): nothing dictated" }
        return "\(date): \(day.words) words in \(day.takes) \(day.takes == 1 ? "take" : "takes")"
    }

    private func ranked(
        _ title: String, _ counts: [DictationStats.Count], unit: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 14, weight: .semibold))
            if counts.isEmpty {
                Text("Not enough yet.").font(.callout).foregroundStyle(.tertiary)
            } else {
                let most = max(counts.first?.count ?? 1, 1)
                VStack(spacing: 0) {
                    ForEach(counts) { entry in
                        HStack(spacing: 10) {
                            Text(entry.name).font(.system(size: 13)).lineLimit(1)
                            Spacer(minLength: 8)
                            // A bar as well as a number: the shape of the distribution is
                            // the point, and a column of figures hides it.
                            Capsule()
                                .fill(Color.accentColor.opacity(0.25))
                                .frame(width: 54 * CGFloat(entry.count) / CGFloat(most), height: 5)
                            Text(entry.count.formatted())
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                                .frame(width: 30, alignment: .trailing)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .help("\(entry.count) \(unit)")
                        if entry.id != counts.last?.id {
                            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 14)
                        }
                    }
                }
                .background(Theme.inset)
                .clipShape(RoundedRectangle(cornerRadius: Theme.groupRadius))
            }
        }
    }
}

private struct Metric: View {
    let value: String
    let label: String
    var footnote: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 28, weight: .regular, design: .serif))
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
            if let footnote {
                Text(footnote).font(.system(size: 10)).foregroundStyle(.tertiary)
            }
        }
        // Top-aligned and stretched to the row's height. The words-a-minute card carries
        // a footnote the others do not, and centred in a row of shorter cards its number
        // sat higher than its neighbours' and the card stood taller than the rest.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.groupRadius).fill(Theme.inset))
    }
}

// MARK: - Dictionary and Snippets

struct DictionaryPane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        PaneCanvas {
            PaneHeader(title: "Dictionary") {
                Button("Add new") {
                    settings.document.refinery.vocabulary.append(
                        VocabularyEntry(spoken: "", written: ""))
                }
                .buttonStyle(PrimaryPill())
            }
            Text("Words Murmur should always write a particular way. Matched whole, ignoring case, in both dictation and meeting notes.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            PairRows(
                rows: $settings.document.refinery.vocabulary,
                emptyMessage: "Nothing yet. Add a word you want spelled a particular way.",
                leadingPrompt: "murmur", trailingPrompt: "Murmur",
                leading: { $0.spoken }, trailing: { $0.written },
                setLeading: { $0.spoken = $1 }, setTrailing: { $0.written = $1 }
            )
        }
    }
}

struct SnippetsPane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        PaneCanvas {
            PaneHeader(title: "Snippets") {
                Button("Add new") {
                    settings.document.refinery.snippets.append(
                        SnippetEntry(cue: "", expansion: ""))
                }
                .buttonStyle(PrimaryPill())
            }
            Text("Text you would rather not retype. Say the cue and Murmur types the expansion. Cues match only as whole phrases.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            PairRows(
                rows: $settings.document.refinery.snippets,
                emptyMessage: "Nothing yet. Add something you type often.",
                leadingPrompt: "my work email", trailingPrompt: "isaac@4thstreetagency.com",
                leading: { $0.cue }, trailing: { $0.expansion },
                setLeading: { $0.cue = $1 }, setTrailing: { $0.expansion = $1 }
            )
        }
    }
}

/// The two-column rows shared by Dictionary and Snippets.
private struct PairRows<Row: Identifiable & Equatable>: View {
    @Binding var rows: [Row]
    let emptyMessage: String
    let leadingPrompt: String
    let trailingPrompt: String
    let leading: (Row) -> String
    let trailing: (Row) -> String
    let setLeading: (inout Row, String) -> Void
    let setTrailing: (inout Row, String) -> Void

    var body: some View {
        if rows.isEmpty {
            Text(emptyMessage)
                .font(.callout).foregroundStyle(.tertiary)
                .padding(.vertical, 8)
        } else {
            BorderedList {
                ForEach(Array($rows.enumerated()), id: \.element.id) { index, $row in
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            TextField(leadingPrompt, text: Binding(
                                get: { leading(row) }, set: { setLeading(&row, $0) }
                            ))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 11)).foregroundStyle(.tertiary)
                            TextField(trailingPrompt, text: Binding(
                                get: { trailing(row) }, set: { setTrailing(&row, $0) }
                            ))
                            Button {
                                rows.removeAll { $0.id == row.id }
                            } label: {
                                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.tertiary)
                            .help("Remove")
                            .accessibilityLabel("Remove")
                        }
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)

                        if index < rows.count - 1 {
                            Rectangle().fill(Theme.hairline).frame(height: 1)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Settings

struct SettingsPane: View {
    @ObservedObject var settings: AppSettings
    /// The calendars it can offer to watch. Shared with the Meetings screen so the list is
    /// read once rather than by each pane that wants it.
    @ObservedObject var meetings: MeetingsModel
    /// Passed in rather than observed, because Settings needs the one line of status and
    /// not the rest of the delegate's changes.
    var delegateStatus: String = ""
    /// The dictation switch, bound straight to the app delegate rather than to the
    /// settings document.
    ///
    /// The delegate owns the keyboard tap, so it has to be the one that writes this.
    /// Writing it here instead would leave the menu bar and the tap disagreeing with the
    /// page, which is the one thing the status line exists to prevent.
    var dictationEnabled: Binding<Bool> = .constant(true)
    @StateObject private var notifications = NotificationAccess()
    @State private var newFiller = ""
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginItemProblem: String?

    var body: some View {
        PaneCanvas {
            PaneHeader(title: "Settings")

            SettingsGroup(title: "General") {
                SettingsRow(
                    title: "Notes and takes folder",
                    detail: settings.vaultRoot.path
                ) {
                    HStack(spacing: 8) {
                        Button("Change") { chooseFolder() }
                        Button("Open") { NSWorkspace.shared.open(settings.vaultRoot) }
                    }
                }
                SettingsRow(
                    title: "Settings file",
                    detail: "Everything on this page is one Markdown-adjacent JSON file you can edit or back up.",
                    showsDivider: false
                ) {
                    Button("Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([settings.settingsFileURL])
                    }
                }
            }

            AgentsSettings(settings: settings)

            SettingsGroup(title: "Dictation") {
                SettingsRow(
                    title: "Dictation",
                    detail: "Off hands the key back to macOS and drops any take in progress. Also in the menu bar."
                ) {
                    Toggle("", isOn: dictationEnabled)
                        .toggleStyle(.switch)
                }
                SettingsRow(title: "Shortcut", detail: "Hold \(HotkeyKey.default.displayName) and speak.") {
                    Text(delegateStatus).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                SettingsRow(
                    title: "Copy to clipboard",
                    detail: "Every take is also copied, so if nothing was selected to type into, paste it where it belongs."
                ) {
                    Toggle("", isOn: $settings.document.copiesDictationToClipboard)
                        .toggleStyle(.switch)
                        .disabled(!dictationEnabled.wrappedValue)
                }
                SettingsRow(
                    title: "Pause media while dictating",
                    detail: "Whatever is playing stops while you speak, and comes back after.",
                    showsDivider: false
                ) {
                    Toggle("", isOn: $settings.document.pausesMediaDuringDictation)
                        .toggleStyle(.switch)
                        .disabled(!dictationEnabled.wrappedValue)
                }
            }

            SettingsGroup(title: "Microphone") {
                SettingsRow(
                    title: "Dictation input",
                    detail: "Murmur records where macOS points unless you choose a device here."
                ) {
                    Picker("", selection: Binding(
                        get: { deviceSelection },
                        set: { settings.document.inputDevice =
                                $0.isEmpty ? .systemDefault : .specific(uid: $0) }
                    )) {
                        Text("System default").tag("")
                        ForEach(AudioDevices.inputs()) { device in
                            Text(device.name).tag(device.uid)
                        }
                    }
                    .frame(width: 210)
                }
                SettingsRow(
                    title: "Record my microphone in notes",
                    detail: "On for meetings, so a note captures both sides. Worth turning off when you are only listening: opening the microphone on a Bluetooth headset drops its playback to mono at half the rate while recording."
                ) {
                    Toggle("", isOn: $settings.document.recordsMicrophoneInNotes)
                        .toggleStyle(.switch)
                }
                SettingsRow(
                    title: "Stop recording when the call ends",
                    detail: "For notes started from the calendar. Murmur watches the app the call is in for as long as it holds the microphone, and stops the recording once it has let go and stayed let go. Nothing is keyed to the meeting's end time, so a meeting running long is fine, and a lull in the conversation is not mistaken for the end.",
                    showsDivider: false
                ) {
                    Toggle("", isOn: $settings.document.stopsRecordingWhenMeetingEnds)
                        .toggleStyle(.switch)
                }
            }

            SettingsGroup(title: "Cleanup") {
                SettingsRow(
                    title: "Remove filler words",
                    detail: "Takes out the ums and uhs without disturbing the sentence around them."
                ) {
                    Toggle("", isOn: $settings.document.refinery.removesFillers)
                        .toggleStyle(.switch)
                }
                SettingsRow(
                    title: "Filler words",
                    detail: "Words that are also ordinary English, such as \"like\" or \"so\", are best left out."
                ) {
                    EmptyView()
                }
                fillerChips
                SettingsRow(
                    title: "Convert spoken numbers to figures",
                    detail: "Turns \"two hundred and fifty dollars\" into \"$250\". Off by default, because it also turns spoken phone numbers and some addresses into the wrong thing.",
                    showsDivider: false
                ) {
                    Toggle("", isOn: $settings.document.refinery.appliesInverseTextNormalization)
                        .toggleStyle(.switch)
                }
            }

            SettingsGroup(title: "Murmur") {
                SettingsRow(
                    title: "Start Murmur when I log in",
                    detail: loginItemProblem
                        ?? "A dictation key that only works after you remember to launch something is one you stop reaching for."
                ) {
                    Toggle("", isOn: Binding(
                        get: { launchAtLogin },
                        set: { wanted in
                            settings.document.launchesAtLogin = wanted
                            loginItemProblem = LoginItem.setEnabled(wanted)
                            launchAtLogin = LoginItem.isEnabled
                        }
                    ))
                    .toggleStyle(.switch)
                }
                SettingsRow(
                    title: "Keep running when the window is closed",
                    detail: "Closing the window leaves Murmur in the menu bar so the dictation key keeps working. Quit from the menu bar to stop it entirely.",
                    showsDivider: false
                ) {
                    Text("Always").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }

            SettingsGroup(title: "Meetings") {
                SettingsRow(
                    title: "Notifications",
                    detail: notifications.explanation
                ) {
                    if notifications.status == .notDetermined {
                        Button("Allow…") { Task { await notifications.request() } }
                    } else if notifications.isAuthorized {
                        Label("On", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12)).foregroundStyle(.green)
                    } else {
                        Button("Open System Settings") { notifications.openSystemSettings() }
                    }
                }
                SettingsRow(
                    title: "Remind me before a meeting",
                    detail: "A card rises from the bottom of the screen shortly before a meeting, with a button that joins the call and starts the note in one go."
                ) {
                    Toggle("", isOn: $settings.document.remindsBeforeMeetings)
                        .toggleStyle(.switch)
                }
                SettingsRow(
                    title: "How early",
                    detail: "Long enough to open the note and settle, short enough that you have not moved on.",
                    showsDivider: false
                ) {
                    Picker("", selection: $settings.document.reminderMinutesBefore) {
                        ForEach([1, 2, 5, 10, 15], id: \.self) { minutes in
                            Text("\(minutes) min").tag(minutes)
                        }
                    }
                    .frame(width: 110)
                    .disabled(!settings.document.remindsBeforeMeetings)
                }
            }

            CalendarChoice(settings: settings, meetings: meetings)

            SettingsGroup(title: "Dictation clean-up") {
                SettingsRow(
                    title: "Tidy dictation with Apple Intelligence",
                    detail: "Fixes punctuation, mishearings and filler before the text is typed. It runs on this Mac, and it costs about a second per take, so it is off unless you want it. Anything typed into a password field is never sent to the model.",
                    showsDivider: false
                ) {
                    Toggle("", isOn: Binding(
                        get: { settings.document.cleansDictationWithModel == true },
                        set: { settings.document.cleansDictationWithModel = $0 }
                    ))
                    .toggleStyle(.switch)
                }
            }

            SettingsGroup(title: "Setup") {
                SettingsRow(
                    title: "Run setup again",
                    detail: "Walks through permissions, folder and a live dictation test.",
                    showsDivider: false
                ) {
                    Button("Start") { settings.document.hasCompletedSetup = false }
                }
            }
        }
        .task {
            await notifications.refresh()
            launchAtLogin = LoginItem.isEnabled
        }
    }

    private var fillerChips: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 78), spacing: 6)],
                alignment: .leading, spacing: 6
            ) {
                ForEach(settings.document.refinery.fillers, id: \.self) { filler in
                    HStack(spacing: 5) {
                        Text(filler).font(.system(size: 12))
                        Button {
                            settings.document.refinery.fillers.removeAll { $0 == filler }
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                        .buttonStyle(.borderless).foregroundStyle(.tertiary)
                        .accessibilityLabel("Remove \(filler)")
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(Theme.card))
                    .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
                }
            }
            HStack(spacing: 8) {
                TextField("Add a filler word", text: $newFiller)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220)
                    .onSubmit(addFiller)
                Button("Add", action: addFiller).disabled(trimmedFiller.isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var trimmedFiller: String {
        newFiller.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func addFiller() {
        let word = trimmedFiller
        guard !word.isEmpty, !settings.document.refinery.fillers.contains(word) else { return }
        settings.document.refinery.fillers.append(word)
        newFiller = ""
    }

    private var deviceSelection: String {
        if case .specific(let uid) = settings.document.inputDevice { return uid }
        return ""
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.vaultRoot
        panel.prompt = "Use this folder"
        if panel.runModal() == .OK, let url = panel.url { settings.vaultRoot = url }
    }
}

/// Which calendars are worth being reminded about.
///
/// Most calendars on a Mac are not meetings: a shared family calendar, a holidays feed, a
/// subscribed schedule. Reminding about all of them trains the user to ignore the card,
/// which costs more than the reminders are worth.
private struct CalendarChoice: View {
    // These were disabled unless reminders were switched on, which was wrong twice over.
    // This list decides which meetings appear on the Meetings screen at all, not only
    // which ones interrupt you, so turning reminders off hid meetings with no way left to
    // bring them back. And even if it only governed reminders, choosing your calendars
    // before switching them on is the order anyone would do it in.
    @ObservedObject var settings: AppSettings
    @ObservedObject var meetings: MeetingsModel

    /// Nil in the document means every calendar, which is what someone who has never
    /// opened this expects. Ticking anything writes an explicit list from then on.
    private var chosen: Set<String> {
        settings.document.meetingCalendarIDs.map(Set.init) ?? Set(meetings.calendars.map(\.id))
    }

    var body: some View {
        SettingsGroup(title: "Calendars to watch") {
            if meetings.calendars.isEmpty {
                SettingsRow(
                    title: "No calendars yet",
                    detail: "Connect your calendar on the Meetings screen and they will appear here.",
                    showsDivider: false
                ) { EmptyView() }
            } else {
                ForEach(Array(meetings.calendars.enumerated()), id: \.element.id) { index, calendar in
                    SettingsRow(
                        title: calendar.title,
                        detail: calendar.account.isEmpty ? "" : calendar.account,
                        showsDivider: index < meetings.calendars.count - 1
                    ) {
                        Toggle("", isOn: Binding(
                            get: { chosen.contains(calendar.id) },
                            set: { on in
                                var ids = chosen
                                if on { ids.insert(calendar.id) } else { ids.remove(calendar.id) }
                                settings.document.meetingCalendarIDs = Array(ids)
                            }
                        ))
                        .toggleStyle(.switch)
                    }
                }
            }
        }
    }
}
