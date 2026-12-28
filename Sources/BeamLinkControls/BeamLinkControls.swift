import AppIntents
import AppKit
import Foundation
import SwiftUI
import WidgetKit

private enum BeamLinkControlBridge {
    static let notificationName = Notification.Name("com.beamlink.macos.control")

    static func trigger(action: String) {
        DistributedNotificationCenter.default().postNotificationName(
            notificationName,
            object: nil,
            userInfo: ["action": action],
            deliverImmediately: true
        )
        if let url = URL(string: "beamlink://\(action)") {
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.beamlink.macos").isEmpty
            if !running {
                NSWorkspace.shared.open(url)
            }
        }
    }
}

struct SendClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Clipboard"
    static let description = IntentDescription("Send your current Mac clipboard to your paired Android device.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        BeamLinkControlBridge.trigger(action: "send-clipboard")
        return .result()
    }
}

struct GetPhoneClipIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Phone Clip"
    static let description = IntentDescription("Pull the latest clipboard item from your paired Android device.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        BeamLinkControlBridge.trigger(action: "get-phone-clip")
        return .result()
    }
}

struct PingPhoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Ping Phone"
    static let description = IntentDescription("Ring your paired Android device.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        BeamLinkControlBridge.trigger(action: "ping")
        return .result()
    }
}

struct OpenBeamLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Open BeamLink"
    static let description = IntentDescription("Open the BeamLink menu bar panel.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        BeamLinkControlBridge.trigger(action: "open")
        return .result()
    }
}

struct SendClipboardControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.beamlink.macos.controls.send-clipboard") {
            ControlWidgetButton(action: SendClipboardIntent()) {
                Label("Send Clipboard", systemImage: "doc.on.clipboard")
            }
        }
        .displayName("Send Clipboard")
        .description("Send your Mac clipboard to Android via BeamLink.")
    }
}

struct GetPhoneClipControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.beamlink.macos.controls.get-phone-clip") {
            ControlWidgetButton(action: GetPhoneClipIntent()) {
                Label("Get Phone Clip", systemImage: "arrow.down.doc")
            }
        }
        .displayName("Get Phone Clip")
        .description("Pull the latest clipboard item from Android via BeamLink.")
    }
}

struct PingPhoneControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.beamlink.macos.controls.ping-phone") {
            ControlWidgetButton(action: PingPhoneIntent()) {
                Label("Ping Phone", systemImage: "bell")
            }
        }
        .displayName("Ping Phone")
        .description("Ring your paired Android phone via BeamLink.")
    }
}

struct OpenBeamLinkControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.beamlink.macos.controls.open") {
            ControlWidgetButton(action: OpenBeamLinkIntent()) {
                Label("BeamLink", systemImage: "arrow.left.arrow.right")
            }
        }
        .displayName("BeamLink")
        .description("Open the BeamLink Control Center panel.")
    }
}

@main
struct BeamLinkControlBundle: WidgetBundle {
    var body: some Widget {
        OpenBeamLinkControl()
        SendClipboardControl()
        GetPhoneClipControl()
        PingPhoneControl()
    }
}

