import AppKit
import Foundation
import UserNotifications

public final class NotificationManager: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    public static let pingNotificationId = "beamlink-ping"
    public static let pingCategoryId = "BEAMLINK_PING"
    public static let stopRingActionId = "STOP_RING"

    private let isAppBundle: Bool
    private var ringTimer: Timer?
    public var onStopRingRequested: (@Sendable () -> Void)?

    public override init() {
        self.isAppBundle = Bundle.main.bundleURL.pathExtension.lowercased() == "app"
        super.init()
    }

    public func startRinging() {
        stopRinging()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.playRingOnce()
            self.ringTimer = Timer.scheduledTimer(withTimeInterval: 1.15, repeats: true) { [weak self] _ in
                self?.playRingOnce()
            }
        }
    }

    public func stopRinging() {
        DispatchQueue.main.async { [weak self] in
            self?.ringTimer?.invalidate()
            self?.ringTimer = nil
        }
        guard isAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.pingNotificationId])
        center.removeDeliveredNotifications(withIdentifiers: [Self.pingNotificationId])
    }

    private func playRingOnce() {
        if let sound = NSSound(named: "Glass") ?? NSSound(named: "Ping") ?? NSSound(named: "Funk") {
            sound.stop()
            sound.play()
        } else {
            NSSound.beep()
        }
    }

    public func requestAuthorizationIfPossible() {
        guard isAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let stopAction = UNNotificationAction(
            identifier: Self.stopRingActionId,
            title: "Stop Ringing",
            options: []
        )
        let pingCategory = UNNotificationCategory(
            identifier: Self.pingCategoryId,
            actions: [stopAction],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
        center.setNotificationCategories([pingCategory])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    public func showPingNotification(title: String, body: String) {
        guard isAppBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = Self.pingCategoryId
        content.interruptionLevel = .timeSensitive
        content.sound = .default
        let req = UNNotificationRequest(
            identifier: Self.pingNotificationId,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.notification.request.identifier == Self.pingNotificationId {
            stopRinging()
            onStopRingRequested?()
        }
        completionHandler()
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

    public func showTransferProgress(id: String, title: String, body: String, progress: Double) {
        guard isAppBundle else { return }
        let clamped = min(1.0, max(0.0, progress))
        let pct = Int((clamped * 100.0).rounded())
        let filled = Int((clamped * 10.0).rounded())
        let bar = String(repeating: "█", count: filled) + String(repeating: "░", count: max(0, 10 - filled))

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = "\(bar) \(pct)% • \(body)"
        content.interruptionLevel = .passive

        let req = UNNotificationRequest(
            identifier: "transfer-\(id)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    public func finishTransferNotification(id: String, title: String, body: String, sound: Bool = false) {
        guard isAppBundle else { return }
        let progressId = "transfer-\(id)"
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [progressId])
        center.removeDeliveredNotifications(withIdentifiers: [progressId])

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if sound {
            content.sound = .default
        }
        let req = UNNotificationRequest(
            identifier: "transfer-done-\(id)",
            content: content,
            trigger: nil
        )
        center.add(req, withCompletionHandler: nil)
    }

    public func dismissTransferNotification(id: String) {
        guard isAppBundle else { return }
        let progressId = "transfer-\(id)"
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [progressId])
        center.removeDeliveredNotifications(withIdentifiers: [progressId])
    }
}
