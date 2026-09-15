import Foundation

public enum MurmurError: Error, Equatable, Sendable {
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
}
