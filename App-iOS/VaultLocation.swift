import Foundation
import SwiftUI

/// Where the phone keeps its notes.
///
/// Two possibilities, and the difference matters to the user rather than to the code.
/// By default the vault is this app's own Documents folder, which needs no permission and
/// shows up in Files under Murmur because the app declares `UIFileSharingEnabled`. That is
/// enough to take notes, and it syncs nowhere.
///
/// The second is a folder the user picks: iCloud Drive, Dropbox, a Git working copy,
/// whatever they already run. The Mac points at the same folder and the sync problem is
/// solved by something that already exists rather than by an account this app would have
/// to keep forever. Reaching outside the app's container needs a security-scoped bookmark,
/// which is what most of this type is.
@MainActor
final class VaultLocation: ObservableObject {
    /// The folder notes are written into right now.
    @Published private(set) var root: URL
    /// The chosen folder's name, or nil when using the app's own container.
    @Published private(set) var externalName: String?
    /// Why the chosen folder is not being used, when that happens.
    @Published var problem: String?

    private static let bookmarkKey = "murmur.vaultBookmark"
    /// Held open for as long as the app is running.
    ///
    /// Balanced in `release()`. A security-scoped URL has to be opened before each read
    /// and closed after, but the vault is one folder used constantly for the life of the
    /// process, and threading an accessor through every file operation would put the
    /// bookmark's rules inside `NoteWriter`, which has no business knowing this app runs
    /// on a phone.
    private var scoped: URL?

    init() {
        root = Self.container
        restore()
    }

    /// The app's own Documents folder. Always available, never needs permission.
    static var container: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Takes the folder the user picked in the importer and remembers it.
    func choose(_ url: URL) {
        release()
        guard url.startAccessingSecurityScopedResource() else {
            problem = "That folder could not be opened. Notes are still being saved inside Murmur."
            return
        }
        do {
            let data = try url.bookmarkData(includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
            scoped = url
            root = url
            externalName = url.lastPathComponent
            problem = nil
        } catch {
            url.stopAccessingSecurityScopedResource()
            problem = "That folder could not be remembered. \(error.localizedDescription)"
        }
    }

    /// Goes back to the app's own folder.
    func useContainer() {
        release()
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        root = Self.container
        externalName = nil
        problem = nil
    }

    /// Reopens the folder chosen on a previous run.
    ///
    /// A bookmark that resolves but cannot be opened is the failure worth handling loudly:
    /// silently writing to a different folder than last time would look like the notes had
    /// been lost.
    private func restore() {
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data, options: [], relativeTo: nil,
            bookmarkDataIsStale: &stale)
        else {
            problem = "Your notes folder could not be found. Notes are being saved inside Murmur."
            return
        }
        guard url.startAccessingSecurityScopedResource() else {
            problem = "Your notes folder could not be opened. Notes are being saved inside Murmur."
            return
        }
        scoped = url
        root = url
        externalName = url.lastPathComponent
        // A stale bookmark still resolved, so it is rewritten rather than reported: the
        // folder moved, the user did nothing wrong, and there is nothing for them to do.
        if stale, let fresh = try? url.bookmarkData(
            includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey)
        }
    }

    private func release() {
        scoped?.stopAccessingSecurityScopedResource()
        scoped = nil
    }
}
