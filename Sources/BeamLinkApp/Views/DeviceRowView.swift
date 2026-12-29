import BeamCore
import BeamPlatform
import SwiftUI

public struct DeviceRowView: View {
    public let device: PairedDevice
    public let onPing: () -> Void
    public let onSendFile: () -> Void
    public var isGlassStyle: Bool = false

    public init(
        device: PairedDevice,
        isGlassStyle: Bool = false,
        onPing: @escaping () -> Void,
        onSendFile: @escaping () -> Void
    ) {
        self.device = device
        self.isGlassStyle = isGlassStyle
        self.onPing = onPing
        self.onSendFile = onSendFile
    }

    public var body: some View {
        HStack(spacing: 10) {
            IconsaxIcon(device.platform == "android" ? "mobile" : "monitor", size: 20)
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
                .help(device.platform == "android" ? "Android device" : "Desktop device")
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name)
                    .font(.subheadline.weight(.medium))
                Text(device.isOnline ? "Online • v\(device.appVersion)" : "Offline")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: onPing) {
                IconsaxIcon("notification", size: 15)
            }
            .buttonStyle(.borderless)
            .beamTooltip("Ping device")
            Button(action: onSendFile) {
                IconsaxIcon("document-upload", size: 15)
            }
            .buttonStyle(.borderless)
            .beamTooltip("Send file or media")
        }
        .padding(.vertical, isGlassStyle ? 3 : 4)
        .padding(.horizontal, isGlassStyle ? 4 : 8)
        .background(
            isGlassStyle
                ? Color.clear
                : Color.primary.opacity(0.04)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

