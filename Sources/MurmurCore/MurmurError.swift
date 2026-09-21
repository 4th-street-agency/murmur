import Foundation

/// Conforms to `LocalizedError`, which is the part that does the work.
///
/// Without it `localizedDescription` ignores the reason and returns
/// "The operation couldn't be completed. (MurmurCore.MurmurError error 0.)". Every place
/// this app shows a failure interpolates `localizedDescription`, so every one of them was
/// printing that instead of the sentence written for it, on both platforms.
public enum MurmurError: Error, LocalizedError, Equatable, Sendable {
    case transcriptionFailed(reason: String)
    case captureFailed(reason: String)
    case injectionRefused(reason: String)
    case vaultUnavailable(reason: String)

    public var reason: String {
        switch self {
        case .transcriptionFailed(let r), .captureFailed(let r),
             .injectionRefused(let r), .vaultUnavailable(let r):
            return r
        }
    }

    public var errorDescription: String? { reason }
}
