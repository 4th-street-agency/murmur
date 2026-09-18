import Foundation

/// What the app knows about a folder beyond the fact that it exists.
///
/// A folder *is* a directory inside the vault, and that directory is the only thing that
/// decides whether the folder exists or what is in it. This type carries the parts a
/// directory cannot hold: the tags new notes in it should start with, and the symbol its
/// tile is drawn with. A folder made in Finder simply has none of this and still works.
public struct NoteFolder: Codable, Sendable, Equatable, Identifiable, Hashable {
    /// The directory name, which is also the display name and the identity.
    public var name: String
    /// Applied to notes created inside this folder, so filing a note tags it.
    public var tags: [String]
    /// An SF Symbol, so a row of folders is scannable rather than six identical tiles.
    public var symbol: String

    public var id: String { name }

    public init(name: String, tags: [String] = [], symbol: String = NoteFolder.defaultSymbol) {
        self.name = name
        self.tags = tags
        self.symbol = symbol
    }

    public static let defaultSymbol = "folder"

    /// The symbols offered when making a folder. Deliberately few: this is a choice made
    /// in a hurry, and a grid of four hundred glyphs is a way to lose a minute.
    public static let symbols = [
        "folder", "briefcase", "person.2", "calendar",
        "lightbulb", "chart.bar", "book", "star",
    ]
}
