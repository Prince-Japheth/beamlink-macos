import AppKit
import BeamCore
import Foundation
import IOKit.pwr_mgt
import UserNotifications

public final class NotificationManager: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    public static let pingNotificationId = "beamlink-ping"
    public static let pingCategoryId = "BEAMLINK_PING"
    public static let stopRingActionId = "STOP_RING"
    public static let mirrorCategoryId = "BEAMLINK_MIRROR_NOTIF"
    public static let mirrorOpenPhoneActionId = "OPEN_PHONE_SCREEN"
    public static let mirrorDismissActionId = "DISMISS_MIRROR"
    public static let callNotificationId = "beamlink-incoming-call"
    public static let callCategoryId = "BEAMLINK_CALL"
    public static let callAnswerActionId = "CALL_ANSWER"
    public static let callRejectActionId = "CALL_REJECT"
    public static let smsCategoryId = "BEAMLINK_SMS"
    public static let smsReplyActionId = "SMS_REPLY"
    public static let codeCategoryId = "BEAMLINK_CODE"
    public static let copyCodeActionId = "COPY_CODE"
    public static let stuckLinkNotificationId = "beamlink-stuck-link"
    public static let stuckLinkCategoryId = "BEAMLINK_STUCK_LINK"
    public static let restartWiFiActionId = "RESTART_WIFI"

    private let isAppBundle: Bool
    private var ringTimer: Timer?
    private var sleepAssertionId: IOPMAssertionID = 0
    private var wakeAssertionId: IOPMAssertionID = 0
    public var onStopRingRequested: (@Sendable () -> Void)?
    public var onOpenPanelRequested: (@Sendable () -> Void)?
    public var onOpenMirroredNotification: (@Sendable () -> Void)?
    public var onCallActionRequested: (@Sendable (String) -> Void)?
    public var onSmsReplyRequested: (@Sendable (String, String) -> Void)?
    public var onCopyCodeRequested: (@Sendable (String) -> Void)?
    public var onRestartWiFiRequested: (@Sendable () -> Void)?

    public override init() {
        self.isAppBundle = Bundle.main.bundleURL.pathExtension.lowercased() == "app"
        super.init()
    }

    public func startRinging() {
        stopRinging()
        wakeDisplayAndPreventSleep()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.playRingOnce()
            let timer = Timer(timeInterval: 1.15, repeats: true) { [weak self] _ in
                self?.playRingOnce()
            }
            RunLoop.main.add(timer, forMode: .common)
            self.ringTimer = timer
        }
    }

    private func wakeDisplayAndPreventSleep() {
        // Wake the display if in display-sleep / Power Nap dark-wake.
        IOPMAssertionDeclareUserActivity(
            "BeamLink Ping" as CFString,
            kIOPMUserActiveLocal,
            &wakeAssertionId
        )
        // Prevent idle sleep while actively ringing.
        if sleepAssertionId == 0 {
            IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "BeamLink Ping Ringing" as CFString,
                &sleepAssertionId
            )
        }
    }

    public func stopRinging() {
        if sleepAssertionId != 0 {
            IOPMAssertionRelease(sleepAssertionId)
            sleepAssertionId = 0
        }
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
        let openPhoneAction = UNNotificationAction(
            identifier: Self.mirrorOpenPhoneActionId,
            title: "Open Phone Screen",
            options: [.foreground]
        )
        let dismissMirrorAction = UNNotificationAction(
            identifier: Self.mirrorDismissActionId,
            title: "Dismiss",
            options: []
        )
        let mirrorCategory = UNNotificationCategory(
            identifier: Self.mirrorCategoryId,
            actions: [openPhoneAction, dismissMirrorAction],
            intentIdentifiers: [],
            options: []
        )
        let answerCallAction = UNNotificationAction(
            identifier: Self.callAnswerActionId,
            title: "Answer",
            options: [.foreground]
        )
        let rejectCallAction = UNNotificationAction(
            identifier: Self.callRejectActionId,
            title: "Decline",
            options: [.destructive]
        )
        let callCategory = UNNotificationCategory(
            identifier: Self.callCategoryId,
            actions: [answerCallAction, rejectCallAction],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
        let replySmsAction = UNTextInputNotificationAction(
            identifier: Self.smsReplyActionId,
            title: "Reply",
            options: [],
            textInputButtonTitle: "Send",
            textInputPlaceholder: "Reply to SMS…"
        )
        let smsCategory = UNNotificationCategory(
            identifier: Self.smsCategoryId,
            actions: [replySmsAction, dismissMirrorAction],
            intentIdentifiers: [],
            options: []
        )
        // Keep this to a single action: macOS then shows it as a direct button
        // on the banner instead of hiding it behind the "Options" menu.
        let codeCategory = UNNotificationCategory(
            identifier: Self.codeCategoryId,
            actions: [
                UNNotificationAction(identifier: Self.copyCodeActionId, title: "Copy Code", options: [])
            ],
            intentIdentifiers: [],
            options: []
        )
        let stuckLinkCategory = UNNotificationCategory(
            identifier: Self.stuckLinkCategoryId,
            actions: [
                UNNotificationAction(identifier: Self.restartWiFiActionId, title: "Restart Wi-Fi", options: [])
            ],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([pingCategory, mirrorCategory, callCategory, smsCategory, codeCategory, stuckLinkCategory])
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
        let req = response.notification.request
        if req.identifier == Self.pingNotificationId {
            stopRinging()
            onStopRingRequested?()
        } else if response.actionIdentifier == Self.callAnswerActionId {
            clearIncomingCallNotification()
            onCallActionRequested?("answer")
        } else if response.actionIdentifier == Self.callRejectActionId {
            clearIncomingCallNotification()
            onCallActionRequested?("reject")
        } else if response.actionIdentifier == Self.smsReplyActionId,
                  let textResponse = response as? UNTextInputNotificationResponse,
                  let sender = req.content.userInfo["smsSender"] as? String {
            let reply = textResponse.userText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !reply.isEmpty {
                onSmsReplyRequested?(sender, reply)
            }
        } else if response.actionIdentifier == Self.copyCodeActionId {
            if let code = req.content.userInfo["code"] as? String {
                onCopyCodeRequested?(code)
            }
        } else if response.actionIdentifier == Self.restartWiFiActionId {
            onRestartWiFiRequested?()
        } else if response.actionIdentifier == Self.mirrorDismissActionId {
            // User dismissed the mirrored alert — no action needed.
        } else if req.content.userInfo["isMirrored"] as? Bool == true ||
                    response.actionIdentifier == Self.mirrorOpenPhoneActionId {
            onOpenMirroredNotification?()
        } else if let path = req.content.userInfo["filePath"] as? String,
                  FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else {
            onOpenPanelRequested?()
        }
        completionHandler()
    }

    public func showIncomingCallNotification(caller: String, number: String) {
        guard isAppBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = "Incoming Call"
        content.body = caller.isEmpty ? (number.isEmpty ? "Unknown Caller" : number) : (number.isEmpty ? caller : "\(caller) (\(number))")
        content.categoryIdentifier = Self.callCategoryId
        content.interruptionLevel = .timeSensitive
        content.sound = .default
        let req = UNNotificationRequest(
            identifier: Self.callNotificationId,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    public func clearIncomingCallNotification() {
        guard isAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.callNotificationId])
        center.removeDeliveredNotifications(withIdentifiers: [Self.callNotificationId])
    }

    public func showSmsNotification(id: String, sender: String, contactName: String?, body: String) {
        guard isAppBundle else { return }
        let content = UNMutableNotificationContent()
        let display = (contactName?.isEmpty == false) ? contactName! : (sender.isEmpty ? "SMS" : sender)
        content.title = "SMS • \(display)"
        content.body = body
        content.categoryIdentifier = Self.smsCategoryId
        content.userInfo = ["smsSender": sender]
        attachCopyCodeAction(to: content)
        content.sound = .default
        let req = UNNotificationRequest(
            identifier: "sms-\(id)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    /// Swaps in the "Copy Code" button when the text contains a verification code.
    private func attachCopyCodeAction(to content: UNMutableNotificationContent) {
        guard let code = VerificationCodeDetector.detect(in: content.body, title: content.title) else { return }
        content.categoryIdentifier = Self.codeCategoryId
        content.userInfo["code"] = code
    }

    public func notifyMirrored(id: String? = nil, title: String, body: String, appName: String, iconPngData: Data? = nil) {
        guard isAppBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = Self.mirrorCategoryId
        content.userInfo = ["isMirrored": true, "appName": appName]
        attachCopyCodeAction(to: content)
        if let iconPngData, !iconPngData.isEmpty {
            let tmpURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("beamlink-appicon-\(UUID().uuidString.lowercased()).png")
            if (try? iconPngData.write(to: tmpURL, options: .atomic)) != nil,
               let attachment = try? UNNotificationAttachment(
                   identifier: "app-icon",
                   url: tmpURL,
                   options: [UNNotificationAttachmentOptionsTypeHintKey: "public.png"]
               ) {
                content.attachments = [attachment]
            } else {
                try? FileManager.default.removeItem(at: tmpURL)
            }
        }
        let identifier = (id?.isEmpty == false) ? id! : UUID().uuidString
        let req = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    public func showStuckLinkNotification(body: String) {
        guard isAppBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = "Wi-Fi Link to Phone Is Stuck"
        content.body = body
        content.categoryIdentifier = Self.stuckLinkCategoryId
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: Self.stuckLinkNotificationId, content: content, trigger: nil),
            withCompletionHandler: nil
        )
    }

    public func clearStuckLinkNotification() {
        guard isAppBundle else { return }
        UNUserNotificationCenter.current()
            .removeDeliveredNotifications(withIdentifiers: [Self.stuckLinkNotificationId])
    }

    public func notify(title: String, body: String, sound: Bool = false, iconPngData: Data? = nil) {
        guard isAppBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let iconPngData, !iconPngData.isEmpty {
            let tmpURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("beamlink-appicon-\(UUID().uuidString.lowercased()).png")
            if (try? iconPngData.write(to: tmpURL, options: .atomic)) != nil,
               let attachment = try? UNNotificationAttachment(
                   identifier: "app-icon",
                   url: tmpURL,
                   options: [UNNotificationAttachmentOptionsTypeHintKey: "public.png"]
               ) {
                content.attachments = [attachment]
            } else {
                try? FileManager.default.removeItem(at: tmpURL)
            }
        }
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
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.interruptionLevel = .active

        let req = UNNotificationRequest(
            identifier: "transfer-\(id)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    public func finishTransferNotification(id: String, title: String, body: String, sound: Bool = false, filePath: String? = nil) {
        guard isAppBundle else { return }
        let progressId = "transfer-\(id)"
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [progressId])
        center.removeDeliveredNotifications(withIdentifiers: [progressId])

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let filePath {
            content.userInfo = ["filePath": filePath]
        }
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
