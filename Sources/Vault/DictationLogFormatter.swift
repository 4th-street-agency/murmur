import Foundation
import MurmurCore

public enum DictationLogFormatter {
    public static func header(for date: Date) -> String {
        """
        ---
        type: dictation
        date: \(VaultLocator.dayFormatter().string(from: date))
        ---

        """
    }

    public static func entry(for take: DictationTake) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: take.startedAt)
        let suffix = take.wasInserted ? "" : " (not inserted)"
        // Appended to the heading rather than given a line of its own, so the file stays
        // something a person reads rather than a log a parser reads.
        let held = take.duration.map { " · \(Int($0.rounded()))s" } ?? ""
        let heard = take.rawText.map { "\n\n> heard: \($0)" } ?? ""
        return """
        ## \(time) · \(take.appName)\(held)\(suffix)
        \(take.text)\(heard)


        """
    }
}
