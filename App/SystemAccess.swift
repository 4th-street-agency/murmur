import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications

/// Whether Murmur may post notifications, and how to change that.
///
/// Asked for from Settings rather than sprung on the user when they first open Meetings. A
/// permission prompt makes more sense next to the switch that needs it than as a surprise.
@MainActor
final class NotificationAccess: ObservableObject {
    @Published private(set) var status: UNAuthorizationStatus = .notDetermined

    func refresh() async {
        status = await UNUserNotificationCenter.current().notificationSettings()
            .authorizationStatus
    }

    func request() async {
        _ = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])
        await refresh()
    }

    /// macOS only shows its prompt once. After a refusal the only way back is System
    /// Settings, so say that rather than offering a button that silently does nothing.
    var explanation: String {
        switch status {
        case .authorized, .provisional:
            "Murmur can remind you before a meeting starts."
        case .denied:
            "Notifications are turned off for Murmur. Turn them back on in System Settings, under Notifications."
        case .notDetermined:
            "Murmur has not asked yet. Reminders will not appear until it does."
        @unknown default:
            "Notification permission is in an unknown state."
        }
    }

    var isAuthorized: Bool { status == .authorized || status == .provisional }

    func openSystemSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.notifications")
        else { return }
        NSWorkspace.shared.open(url)
    }
}

/// Starting Murmur when the Mac starts.
///
/// A dictation key that only works after you remember to launch something is a dictation
/// key you stop reaching for.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// - Returns: nil on success, or a message worth showing the user.
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            // Registration fails for a build running from a derived data path rather than
            // /Applications, which is exactly the case during development, so the reason
            // is surfaced instead of the switch silently springing back.
            return "Could not change this. \(error.localizedDescription)"
        }
    }
}
