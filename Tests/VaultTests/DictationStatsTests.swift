import Foundation
import MurmurCore
import Testing
@testable import Vault

struct DictationStatsTests {
    // MARK: - Heading parsing

    @Test func itReadsAnAppFromAHeading() {
        #expect(DictationStatsReader.heading("13:12 · Claude").0 == "Claude")
    }

    @Test func itReadsADurationWhenOneIsThere() {
        let (app, seconds) = DictationStatsReader.heading("13:12 · Claude · 8s")
        #expect(app == "Claude")
        #expect(seconds == 8)
    }

    /// Takes recorded before durations existed have none, which is normal rather than an
    /// error. They still count toward words, just not toward words per minute.
    @Test func aHeadingWithoutADurationIsStillValid() {
        let (app, seconds) = DictationStatsReader.heading("13:12 · Claude")
        #expect(app == "Claude")
        #expect(seconds == nil)
    }

    @Test func itStripsTheNotInsertedMarkerFromTheAppName() {
        #expect(DictationStatsReader.heading("13:15 · Passwords (not inserted)").0 == "Passwords")
    }

    // MARK: - Entry extraction

    private let log = """
        ---
        type: dictation
        date: 2026-09-18
        ---
        ## 09:01 · Claude · 6s
        ship the warranty pages today

        ## 09:05 · Slack
        warranty pages again

        > heard: um warranty pages again

        ## 09:10 · Passwords (not inserted)
        \(DictationTake.redactionPlaceholder)

        """

    @Test func itFindsEveryTakeInADay() {
        #expect(DictationStatsReader.entries(in: log).count == 3)
    }

    /// The raw transcript is a second copy of the same words. Counting it would double
    /// every number on the page.
    @Test func itIgnoresTheHeardLine() {
        let slack = DictationStatsReader.entries(in: log).first { $0.app == "Slack" }
        #expect(slack?.text == "warranty pages again")
    }

    // MARK: - Whole-vault statistics

    private func vault(with log: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("murmur-stats-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("dictation", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let today = DateFormatter()
        today.dateFormat = "yyyy-MM-dd"
        try log.write(
            to: folder.appendingPathComponent("\(today.string(from: Date())).md"),
            atomically: true, encoding: .utf8)
        return root
    }

    @Test func itCountsWordsAndTakes() throws {
        let stats = DictationStatsReader.stats(root: try vault(with: log))
        // The redacted take holds no words the user said, so it is not counted.
        #expect(stats.totalTakes == 2)
        #expect(stats.totalWords == 8)
        #expect(stats.averageWordsPerTake == 4)
    }

    /// A refused take stores a placeholder, not speech. Counting it would inflate the
    /// totals with text that was never said.
    @Test func itExcludesRedactedTakes() throws {
        let stats = DictationStatsReader.stats(root: try vault(with: log))
        #expect(!stats.topWords.contains { $0.name.contains("redacted") })
    }

    @Test func itAveragesWordsPerMinuteOverTimedTakesOnly() throws {
        let stats = DictationStatsReader.stats(root: try vault(with: log))
        // Only the 6s take carries a duration: 5 words in 6 seconds is 50 a minute.
        #expect(stats.timedTakes == 1)
        #expect(stats.wordsPerMinute == 50)
    }

    @Test func itRanksWordsIgnoringTheCommonOnes() throws {
        let stats = DictationStatsReader.stats(root: try vault(with: log))
        // "warranty" and "pages" both appear twice and tie. Ties break alphabetically so
        // the list does not reshuffle between reads, which is why "pages" leads.
        #expect(stats.topWords.prefix(2).map(\.name) == ["pages", "warranty"])
        #expect(stats.topWords.prefix(2).allSatisfy { $0.count == 2 })
        #expect(!stats.topWords.contains { $0.name == "the" })
        #expect(!stats.topWords.contains { $0.name == "today" && $0.count > 1 })
    }

    /// Contractions are written with their apostrophe, and the ignore list holds them
    /// without one. "Let's" ranked among the things the user talks about because "let's"
    /// is not "lets", and a typographic apostrophe split "let’s" into "let" and "s".
    @Test func itIgnoresCommonContractionsHoweverTheApostropheIsWritten() throws {
        let contractions = """
            # Dictation

            ## 10:00 · Slack
            Let's ship it. That's what I'm saying, don't worry. Let’s ship. That’s fine.

            """
        let stats = DictationStatsReader.stats(root: try vault(with: contractions))
        let names = Set(stats.topWords.map(\.name))
        for leaked in ["let's", "let’s", "lets", "let", "that's", "that’s", "i'm", "don't"] {
            #expect(!names.contains(leaked), "\(leaked) is not something anyone talks about")
        }
        #expect(names.contains("ship"))
        #expect(stats.topWords.first { $0.name == "ship" }?.count == 2)
    }

    /// Ordering has to be stable, or the page reshuffles every time it is opened.
    @Test func equalCountsAlwaysComeBackInTheSameOrder() throws {
        let root = try vault(with: log)
        let first = DictationStatsReader.stats(root: root).topWords.map(\.name)
        let second = DictationStatsReader.stats(root: root).topWords.map(\.name)
        #expect(first == second)
    }

    @Test func itRanksTheAppsDictatedInto() throws {
        let stats = DictationStatsReader.stats(root: try vault(with: log))
        #expect(Set(stats.topApps.map(\.name)) == ["Claude", "Slack"])
    }

    @Test func anEmptyVaultReportsNothingRatherThanCrashing() {
        let stats = DictationStatsReader.stats(
            root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        #expect(stats.isEmpty)
        #expect(stats.wordsPerMinute == nil)
        #expect(stats.averageWordsPerTake == 0)
    }
}

/// The activity chart plots days along an axis, so the days have to be every day rather
/// than only the ones with something on them.
struct DictationActivityTests {
    private func vault(days: [(offset: Int, text: String)]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("murmur-activity-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("dictation", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let naming = DateFormatter()
        naming.dateFormat = "yyyy-MM-dd"
        for day in days {
            let date = Calendar.current.date(byAdding: .day, value: -day.offset, to: Date())!
            try "---\ntype: dictation\n---\n## 09:00 · Claude · 10s\n\(day.text)\n"
                .write(to: folder.appendingPathComponent("\(naming.string(from: date)).md"),
                       atomically: true, encoding: .utf8)
        }
        return root
    }

    @Test func itReturnsOneEntryPerDayInTheWindow() throws {
        let stats = DictationStatsReader.stats(
            root: try vault(days: [(0, "today words here"), (5, "older words here")]), days: 14)
        #expect(stats.days.count == 14)
    }

    @Test func quietDaysAreZeroRatherThanMissing() throws {
        let stats = DictationStatsReader.stats(
            root: try vault(days: [(0, "today words here")]), days: 7)
        #expect(stats.days.filter { $0.words == 0 }.count == 6)
        #expect(stats.days.last?.words == 3)
    }

    @Test func theDaysRunOldestToNewest() throws {
        let stats = DictationStatsReader.stats(
            root: try vault(days: [(0, "one two three")]), days: 7)
        #expect(stats.days == stats.days.sorted { $0.date < $1.date })
        #expect(Calendar.current.isDateInToday(stats.days.last!.date))
    }
}
