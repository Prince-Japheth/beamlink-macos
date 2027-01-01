import CoreWLAN
import Foundation

/// Turns Wi-Fi off and on. macOS then rejoins the last network, which clears a stuck link.
public enum WiFiRestarter {
    public static func restart() async throws {
        try setPower(false)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        do {
            try setPower(true)
        } catch {
            // Never leave the user with Wi-Fi off because of one failed attempt.
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            try setPower(true)
        }
    }

    private static func setPower(_ on: Bool) throws {
        guard let interface = CWWiFiClient.shared().interface() else {
            throw NSError(
                domain: "WiFiRestarter",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "No Wi-Fi interface found."]
            )
        }
        try interface.setPower(on)
    }
}
