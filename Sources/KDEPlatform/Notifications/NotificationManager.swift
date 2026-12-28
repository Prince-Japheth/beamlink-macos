import AppKit
import Foundation
import UserNotifications

public final class NotificationManager: @unchecked Sendable {
    private let isAppBundle: Bool

    public init() {
        self.isAppBundle = Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    public func requestAuthorizationIfPossible() {
        guard isAppBundle else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    public func notify(title: String, body: String, sound: Bool = false) {
        guard isAppBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if sound {
            content.sound = .default
        }
        let req = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }
}

