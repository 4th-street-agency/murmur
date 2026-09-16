import Foundation

/// Converts spoken-form text to written form, for example "two hundred" to "200".
///
/// A protocol so `Refinery` can offer inverse text normalization without depending on
/// FluidAudio. The rules stay testable against a stub with no model on disk, and the one
/// implementation that needs a 451MB dependency lives next to the rest of the speech code.
public protocol TextNormalizing: Sendable {
    func normalize(_ text: String) -> String
}
