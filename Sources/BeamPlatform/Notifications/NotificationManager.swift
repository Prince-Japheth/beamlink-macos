import AppKit
import Foundation
import UserNotifications

public final class NotificationManager: @unchecked Sendable {
    private let isAppBundle: Bool
    private var ringTimer: Timer?
    private var ringCount = 0

    public init() {
        self.isAppBundle = Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    public func startRinging(times: Int = 8) {
        stopRinging()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.ringCount = 0
            self.playRingOnce()
            self.ringTimer = Timer.scheduledTimer(withTimeInterval: 1.15, repeats: true) { [weak self] timer in
                guard let self else {
                    timer.invalidate()
                    return
                }
                self.ringCount += 1
                if self.ringCount >= times {
                    timer.invalidate()
                    self.ringTimer = nil
                    return
                }
                self.playRingOnce()
            }
        }
    }

    public func stopRinging() {
        DispatchQueue.main.async { [weak self] in
            self?.ringTimer?.invalidate()
            self?.ringTimer = nil
        }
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
