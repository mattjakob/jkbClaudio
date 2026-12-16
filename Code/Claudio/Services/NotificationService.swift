import Foundation
import UserNotifications

@MainActor
@Observable
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()
    private(set) var enabled = UserDefaults.standard.bool(forKey: "usageAlerts")
    private(set) var denied = false
    private(set) var requesting = false
    private(set) var errorMessage: String?

    func setup() async {
        UNUserNotificationCenter.current().delegate = self
        await checkPermission()
    }

    func checkPermission() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        denied = settings.authorizationStatus == .denied
        if denied || settings.authorizationStatus == .notDetermined { save(false) }
    }

    func setEnabled(_ value: Bool) async {
        guard !requesting else { return }
        errorMessage = nil
        guard value else {
            save(false)
            return
        }
        requesting = true
        defer { requesting = false }
        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            save(granted)
            denied = !granted
        } catch {
            errorMessage = "Couldn’t request notification permission. Check System Settings."
        }
    }

    private func save(_ value: Bool) {
        enabled = value
        UserDefaults.standard.set(value, forKey: "usageAlerts")
    }

    func sendUsageMilestone(provider: Provider, window: UsageWindow, percentage: Int) {
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(provider.name) · \(window.name)"
        content.body = "Usage reached \(percentage)%"
        content.sound = .default
        let request = UNNotificationRequest(identifier: "\(provider.id)-\(window.id)-\(percentage)",
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
