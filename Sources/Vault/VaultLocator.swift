import Foundation

public enum VaultLocator {
    static func dayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    public static func dictationLogPath(for date: Date) -> String {
        "dictation/\(dayFormatter().string(from: date)).md"
    }
}
