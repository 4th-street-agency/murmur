import Foundation
import MurmurCore

/// What the vault can tell you about your own dictation.
///
/// Computed by reading the Markdown files rather than kept in a database beside them. The
/// files are the record, so a take deleted by hand disappears from the numbers too, which
/// is the behaviour someone editing their own notes would expect.
public struct DictationStats: Sendable, Equatable {
    public struct Day: Sendable, Equatable, Identifiable {
        public let date: Date
        public let words: Int
        public let takes: Int
        public var id: Date { date }
    }

    public struct Count: Sendable, Equatable, Identifiable {
        public let name: String
        public let count: Int
        public var id: String { name }
    }

    public var totalWords = 0
    public var totalTakes = 0
    public var days: [Day] = []
    public var topWords: [Count] = []
    public var topApps: [Count] = []
    /// Takes carrying a duration, which is what words per minute is averaged over.
    public var timedTakes = 0
    public var wordsPerMinute: Int?

    public init() {}

    public var averageWordsPerTake: Int {
        totalTakes == 0 ? 0 : Int((Double(totalWords) / Double(totalTakes)).rounded())
    }

    public var isEmpty: Bool { totalTakes == 0 }

    /// Words too common to be interesting. Without this the answer is always "the", which
    /// tells you nothing about what you talk about.
    static let ignored: Set<String> = [
        "the", "a", "an", "and", "or", "but", "if", "so", "to", "of", "in", "on", "at",
        "for", "with", "that", "this", "it", "is", "are", "was", "were", "be", "been",
        "i", "you", "we", "they", "he", "she", "me", "my", "our", "your", "their",
        "do", "does", "did", "have", "has", "had", "will", "would", "can", "could",
        "just", "like", "get", "got", "go", "going", "think", "know", "want", "need",
        "not", "no", "yes", "okay", "ok", "well", "really", "there", "here", "what",
        "when", "then", "than", "as", "up", "out", "about", "from", "by", "into", "all",
        "some", "any", "one", "two", "also", "very", "more", "most", "them", "us", "its",
        "im", "its", "thats", "dont", "lets", "were", "youre", "theyre",
    ]
}

public enum DictationStatsReader {
    /// The straight apostrophe speech-to-text writes, and the typographic one a tidied
    /// take can come back with.
    static let apostrophes: Set<Character> = ["'", "\u{2019}"]

    /// Reads every dictation log under `root` and summarises it.
    public static func stats(root: URL, days: Int = 30, now: Date = Date()) -> DictationStats {
        let folder = root.appendingPathComponent("dictation", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? []

        var stats = DictationStats()
        var wordCounts: [String: Int] = [:]
        var appCounts: [String: Int] = [:]
        var byDay: [Date: (words: Int, takes: Int)] = [:]
        var timedWords = 0
        var timedSeconds: TimeInterval = 0

        let calendar = Calendar.current
        let earliest = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now))

        for file in files where file.pathExtension == "md" {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            guard let day = dayOf(file: file), let earliest, day >= earliest else { continue }

            for entry in entries(in: text) {
                // A refused take holds a redaction placeholder rather than words. Counting
                // it would inflate the totals with text the user never said.
                guard !entry.text.hasPrefix(DictationTake.redactionPlaceholder) else { continue }

                let words = entry.text.split { !$0.isLetter && !$0.isNumber && !Self.apostrophes.contains($0) }
                    .map(String.init)
                guard !words.isEmpty else { continue }

                stats.totalTakes += 1
                stats.totalWords += words.count
                appCounts[entry.app, default: 0] += 1
                byDay[day, default: (0, 0)].words += words.count
                byDay[day, default: (0, 0)].takes += 1

                if let seconds = entry.seconds, seconds > 0 {
                    stats.timedTakes += 1
                    timedWords += words.count
                    timedSeconds += seconds
                }

                for word in words {
                    // One apostrophe for counting, whichever the text was written with, so
                    // "let's" and "let’s" are one word.
                    let normalised = String(word.lowercased().map { Self.apostrophes.contains($0) ? "'" : $0 })
                        .trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                    // Looked up without it. The ignore list spells contractions bare, and
                    // dictation writes them properly, so "let's" was never matched against
                    // "lets" and every contraction ranked as a topic.
                    let bare = normalised.replacingOccurrences(of: "'", with: "")
                    guard normalised.count > 2, !DictationStats.ignored.contains(bare)
                    else { continue }
                    wordCounts[normalised, default: 0] += 1
                }
            }
        }

        if timedSeconds > 0 {
            stats.wordsPerMinute = Int((Double(timedWords) / (timedSeconds / 60)).rounded())
        }
        // Every day in the window, including the silent ones. A chart that omits them
        // spaces its bars by activity rather than by date, so the axis stops being time.
        stats.days = (0..<days).reversed().compactMap { offset in
            guard let date = calendar.date(
                byAdding: .day, value: -offset, to: calendar.startOfDay(for: now))
            else { return nil }
            let found = byDay[date]
            return DictationStats.Day(
                date: date, words: found?.words ?? 0, takes: found?.takes ?? 0)
        }
        stats.topWords = top(wordCounts, limit: 12)
        stats.topApps = top(appCounts, limit: 6)
        return stats
    }

    private static func top(_ counts: [String: Int], limit: Int) -> [DictationStats.Count] {
        counts
            // Ties broken alphabetically, so the list does not reshuffle between reads.
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit)
            .map { DictationStats.Count(name: $0.key, count: $0.value) }
    }

    struct Entry: Equatable {
        let app: String
        let seconds: TimeInterval?
        let text: String
    }

    /// Pulls takes out of one day's log.
    ///
    /// The heading is `## HH:mm · App[ · Ns][ (not inserted)]`. The duration is recent, so
    /// its absence is normal rather than an error.
    static func entries(in markdown: String) -> [Entry] {
        var entries: [Entry] = []
        var app: String?
        var seconds: TimeInterval?
        var body: [String] = []

        func flush() {
            guard let app else { return }
            let text = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { entries.append(Entry(app: app, seconds: seconds, text: text)) }
        }

        for line in markdown.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                flush()
                body = []
                (app, seconds) = heading(String(line.dropFirst(3)))
                continue
            }
            // The raw transcript is a second copy of the same take; counting it would
            // double every number.
            guard app != nil, !line.hasPrefix("> heard:") else { continue }
            body.append(line)
        }
        flush()
        return entries
    }

    static func heading(_ line: String) -> (String?, TimeInterval?) {
        let parts = line.components(separatedBy: " · ").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard parts.count >= 2 else { return (nil, nil) }
        var app = parts[1]
        var seconds: TimeInterval?
        if parts.count >= 3, parts[2].hasSuffix("s"),
           let value = Double(parts[2].dropLast()) {
            seconds = value
        }
        for marker in [" (not inserted)"] where app.hasSuffix(marker) {
            app = String(app.dropLast(marker.count))
        }
        return (app.isEmpty ? nil : app, seconds)
    }

    private static func dayOf(file: URL) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: file.deletingPathExtension().lastPathComponent)
    }
}
