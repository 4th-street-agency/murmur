import Foundation

/// What a media application last said it was doing.
public enum ReportedPlayerState: Sendable, Equatable {
    case playing, paused, stopped
}

/// Answers what a media application last reported, and when it reported it.
@MainActor
public protocol PlayerStateReporting: AnyObject {
    func latest(for bundleID: String) -> (state: ReportedPlayerState, at: ContinuousClock.Instant)?
}

/// Listens for the playback notifications that Music and Spotify post on every state change.
///
/// These describe what the application is doing, not what reaches the speakers, so they are
/// the one signal that does not lag behind a pause. The distributed notification center
/// delivers them to any process without an entitlement or a user permission.
@MainActor
public final class DistributedPlayerStateObserver: PlayerStateReporting {
    /// The notification each application posts, and the bundle it belongs to.
    private static let sources: [(notification: String, bundleID: String)] = [
        ("com.apple.Music.playerInfo", "com.apple.Music"),
        ("com.spotify.client.PlaybackStateChanged", "com.spotify.client"),
    ]

    /// The applications this observer can say anything about.
    public static var reportingBundleIDs: Set<String> {
        Set(sources.map(\.bundleID))
    }

    private var latestByBundle: [String: (state: ReportedPlayerState, at: ContinuousClock.Instant)] = [:]

    /// The registrations with the notification center, kept so `deinit` can remove them.
    nonisolated(unsafe) private var tokens: [NSObjectProtocol] = []

    public init() {
        tokens = Self.sources.map { source in
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name(source.notification),
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let state = Self.state(notification.userInfo?["Player State"] as? String)
                else { return }
                MainActor.assumeIsolated { self?.record(state, for: source.bundleID) }
            }
        }
    }

    deinit {
        for token in tokens {
            DistributedNotificationCenter.default().removeObserver(token)
        }
    }

    public func latest(for bundleID: String) -> (state: ReportedPlayerState, at: ContinuousClock.Instant)? {
        latestByBundle[bundleID]
    }

    private func record(_ state: ReportedPlayerState, for bundleID: String) {
        latestByBundle[bundleID] = (state, .now)
    }

    /// Music and Spotify both use these three words in the "Player State" field.
    private static func state(_ raw: String?) -> ReportedPlayerState? {
        switch raw {
        case "Playing": .playing
        case "Paused": .paused
        case "Stopped": .stopped
        default: nil
        }
    }
}
