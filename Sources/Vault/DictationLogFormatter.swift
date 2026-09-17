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
        let heard = take.rawText.map { "\n\n> heard: \($0)" } ?? ""
        return """
        ## \(time) · \(take.appName)\(suffix)
        \(take.text)\(heard)


        """
    }
}
