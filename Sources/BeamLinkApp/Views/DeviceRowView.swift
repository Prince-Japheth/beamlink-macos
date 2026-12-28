import BeamCore
import SwiftUI

public struct DeviceRowView: View {
    public let device: PairedDevice
    public let onPing: () -> Void
    public let onSendFile: () -> Void

    public init(device: PairedDevice, onPing: @escaping () -> Void, onSendFile: @escaping () -> Void) {
        self.device = device
        self.onPing = onPing
        self.onSendFile = onSendFile
    }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.platform == "android" ? "smartphone" : "desktopcomputer")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name)
                    .font(.subheadline.weight(.medium))
                Text(device.isOnline ? "Online • v\(device.appVersion)" : "Offline")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: onPing) {
                Image(systemName: "bell")
            }
            .buttonStyle(.borderless)
            .help("Ping device")
            Button(action: onSendFile) {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.borderless)
            .help("Send file or media")
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

