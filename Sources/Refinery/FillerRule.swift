import Foundation

/// Removes filler words and repairs what their removal leaves behind.
///
/// Deleting the word is the easy half. "Um, so I think" becomes ", so I think" unless the
/// orphaned punctuation goes with it and the new first word is re-capitalised, which is why
/// this rule owns that repair rather than leaving it to the tidy pass: only this rule knows
/// that a word was removed from the front.
public enum FillerRule {
    public static func apply(_ text: String, fillers: [String]) -> String {
        guard !fillers.isEmpty, !text.isEmpty else { return text }

        let lowered = Set(fillers.map { $0.lowercased() })
        let startedCapitalised = text.first?.isUppercase ?? false

        // Split into words while remembering the punctuation attached to each, so a filler
        // takes its trailing comma with it and an ordinary word keeps its full stop.
        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        var kept: [String] = []
        var removedAny = false
        for word in words {
            let bare = word
                .trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
                .lowercased()
            if lowered.contains(bare) {
                removedAny = true
                continue
            }
            kept.append(String(word))
        }

        // Whitespace belongs to the tidy rule, which runs later. Rebuilding the string via
        // split/join collapses irregular spacing as a side effect, so only do it when a
        // filler actually matched; otherwise the input is returned exactly as given.
        guard removedAny else { return text }

        // Never empty a take: a take that was only fillers is returned untouched, so the
        // user still sees what they said rather than nothing at all.
        guard !kept.isEmpty else { return text }

        var result = kept.joined(separator: " ")
        if startedCapitalised, let first = result.first, first.isLowercase {
            result.replaceSubrange(result.startIndex...result.startIndex,
                                   with: String(first).uppercased())
        }
        return result
    }
}
