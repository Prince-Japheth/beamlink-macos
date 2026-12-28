import Foundation
import ServiceManagement

public enum LaunchAtLoginManager {
    public static var isEnabled: Bool {
        guard Bundle.main.bundleURL.pathExtension.lowercased() == "app" else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    public static func setEnabled(_ enabled: Bool) throws {
        guard Bundle.main.bundleURL.pathExtension.lowercased() == "app" else { return }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

