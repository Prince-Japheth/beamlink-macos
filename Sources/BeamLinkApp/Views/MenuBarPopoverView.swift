import BeamCore
import BeamPlatform
import SwiftUI

public struct MenuBarPopoverView: View {
    @ObservedObject var viewModel: AppViewModel
    public var onOpenSettings: () -> Void
    public var onOpenScreenShare: () -> Void
    public var onClosePanel: () -> Void
    public var onContentSizeChanged: () -> Void

    public init(
        viewModel: AppViewModel,
        onOpenSettings: @escaping () -> Void = {},
        onOpenScreenShare: @escaping () -> Void = {},
        onClosePanel: @escaping () -> Void = {},
        onContentSizeChanged: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.onOpenSettings = onOpenSettings
        self.onOpenScreenShare = onOpenScreenShare
        self.onClosePanel = onClosePanel
        self.onContentSizeChanged = onContentSizeChanged
    }

    private var glassStyle: LiquidGlassStyle {
        viewModel.preferences.liquidGlassStyle
    }

    private var tintOpacity: Double {
        viewModel.preferences.liquidGlassTintOpacity
    }

    private var useModularGlass: Bool {
        glassStyle != .off && viewModel.preferences.liquidGlassModularLayout
    }

    private var hasTransfersOrFeedback: Bool {
        !viewModel.activeTransfers.isEmpty ||
            !viewModel.recentTransfers.isEmpty ||
            viewModel.lastFeedback != nil
    }

    private var layoutTrigger: String {
        "\(viewModel.activeTransfers.count)-\(viewModel.recentTransfers.count)-\(viewModel.isRinging)-\(viewModel.lastFeedback ?? "")-\(viewModel.peers.count)-\(viewModel.screenShareRole)-\(glassStyle.rawValue)-\(useModularGlass)"
    }

    public var body: some View {
        Group {
            if useModularGlass {
                modularControlCenterLayout
            } else {
                unifiedCardLayout
            }
        }
            .frame(width: 340)
            .fixedSize(horizontal: true, vertical: true)
            .padding(32)
            .onChange(of: layoutTrigger) { _, _ in
                onContentSizeChanged()
            }
    }

    // MARK: - Floating Control Center Modules (macOS 26/27 Liquid Glass)

    private var modularControlCenterLayout: some View {
        BeamGlassContainer(spacing: 10) {
            VStack(spacing: 10) {
                // Header + Paired Devices squircle card
                VStack(alignment: .leading, spacing: 10) {
                    headerSection
                    Divider()
                    devicesSection(isGlass: true)
                }
                .padding(14)
                .beamGlassSurface(
                    style: glassStyle,
                    tintOpacity: tintOpacity,
                    interactive: false,
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                )

                // Conditional Ringing capsule
                if viewModel.isRinging {
                    ringingBanner
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .beamGlassSurface(
                            style: glassStyle,
                            tintOpacity: tintOpacity,
                            interactive: true,
                            accentTint: .red.opacity(0.28),
                            in: Capsule()
                        )
                }

                // Floating action capsules (Control Center Wi-Fi / Bluetooth / AirDrop silhouette)
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        actionPill(
                            title: "Send Clipboard",
                            icon: "clipboard-export",
                            help: "Send current Mac clipboard to paired device",
                            modular: true
                        ) {
                            viewModel.sendClipboardNow()
                        }

                        actionPill(
                            title: "Get Phone Clip",
                            icon: "received",
                            help: "Pull the latest clipboard item from your Android phone",
                            modular: true
                        ) {
                            viewModel.requestPhoneClipboard()
                        }
                    }

                    HStack(spacing: 8) {
                        actionPill(
                            title: "Send File",
                            icon: "send-2",
                            help: "Choose a file or media to send",
                            modular: true
                        ) {
                            onClosePanel()
                            viewModel.pickAndSendFile()
                        }

                        holdToTalkButton(modular: true)
                    }

                    screenShareRow(modular: true)
                }

                // Auto-sync row (Clipboard + Notifications side-by-side with clear section label)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Auto-sync")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)

                    HStack(spacing: 10) {
                        Toggle("Clipboard", isOn: Binding(
                            get: { viewModel.preferences.autoSyncEnabled },
                            set: { viewModel.toggleAutoSync($0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.subheadline.weight(.medium))

                        Spacer(minLength: 4)

                        Toggle("Notifications", isOn: Binding(
                            get: { viewModel.preferences.syncNotifications },
                            set: {
                                viewModel.preferences.syncNotifications = $0
                                viewModel.savePreferences()
                            }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.subheadline.weight(.medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity)
                    .beamGlassSurface(
                        style: glassStyle,
                        tintOpacity: tintOpacity,
                        interactive: true,
                        in: Capsule()
                    )
                }

                // Conditional Transfers & Feedback squircle card
                if hasTransfersOrFeedback {
                    VStack(alignment: .leading, spacing: 8) {
                        if !viewModel.activeTransfers.isEmpty || !viewModel.recentTransfers.isEmpty {
                            TransferListView(viewModel: viewModel)
                        }
                        if let feedback = viewModel.lastFeedback {
                            Text(feedback)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .beamGlassSurface(
                        style: glassStyle,
                        tintOpacity: tintOpacity,
                        interactive: false,
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                    )
                }

                // Footer action capsules
                HStack(spacing: 8) {
                    Button {
                        onOpenSettings()
                    } label: {
                        HStack(spacing: 6) {
                            IconsaxIcon("setting-2", size: 14)
                            Text("Pairing & Settings")
                                .font(.subheadline.weight(.medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Open Pairing & Settings")
                    .beamGlassSurface(
                        style: glassStyle,
                        tintOpacity: tintOpacity,
                        interactive: true,
                        in: Capsule()
                    )

                    Button {
                        NSApplication.shared.terminate(nil)
                    } label: {
                        Text("Quit")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 8)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Quit BeamLink")
                    .beamGlassSurface(
                        style: glassStyle,
                        tintOpacity: tintOpacity,
                        interactive: true,
                        in: Capsule()
                    )
                }
            }
        }
    }

    // MARK: - Unified Single-Card Layout (Unified Glass or Classic Solid)

    private var unifiedCardLayout: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            if viewModel.isRinging {
                ringingBanner
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            Divider()
            devicesSection(isGlass: glassStyle != .off)
            Divider()

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    actionPill(
                        title: "Send Clipboard",
                        icon: "clipboard-export",
                        help: "Send current Mac clipboard to paired device",
                        modular: false
                    ) {
                        viewModel.sendClipboardNow()
                    }

                    actionPill(
                        title: "Get Phone Clip",
                        icon: "received",
                        help: "Pull the latest clipboard item from your Android phone",
                        modular: false
                    ) {
                        viewModel.requestPhoneClipboard()
                    }
                }

                HStack(spacing: 8) {
                    actionPill(
                        title: "Send File",
                        icon: "send-2",
                        help: "Choose a file or media to send",
                        modular: false
                    ) {
                        onClosePanel()
                        viewModel.pickAndSendFile()
                    }

                    holdToTalkButton(modular: false)
                }

                screenShareRow(modular: false)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Auto-sync")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Toggle("Clipboard", isOn: Binding(
                        get: { viewModel.preferences.autoSyncEnabled },
                        set: { viewModel.toggleAutoSync($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.subheadline)

                    Spacer(minLength: 4)

                    Toggle("Notifications", isOn: Binding(
                        get: { viewModel.preferences.syncNotifications },
                        set: {
                            viewModel.preferences.syncNotifications = $0
                            viewModel.savePreferences()
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.subheadline)
                }
            }

            if !viewModel.activeTransfers.isEmpty || !viewModel.recentTransfers.isEmpty {
                Divider()
                TransferListView(viewModel: viewModel)
            }

            if let feedback = viewModel.lastFeedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Divider()
            HStack {
                Button("Pairing & Settings") {
                    onOpenSettings()
                }
                .buttonStyle(.link)
                Spacer()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
            .font(.subheadline)
        }
        .padding(14)
        .beamGlassSurface(
            style: glassStyle,
            tintOpacity: tintOpacity,
            interactive: false,
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            if glassStyle == .off {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Shared Sections

    private var headerSection: some View {
        HStack {
            Circle()
                .fill(statusColor)
                .frame(width: 9, height: 9)
                .help(viewModel.connectionState.rawValue)
            VStack(alignment: .leading, spacing: 1) {
                Text("BeamLink")
                    .font(.headline)
                Text(viewModel.connectionState.rawValue + (viewModel.peers.isEmpty ? "" : " • \(viewModel.peers.count) device"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                viewModel.reconnect()
            } label: {
                IconsaxIcon("refresh", size: 14)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(useModularGlass ? 0.06 : 0.0), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .beamTooltip("Reconnect", edge: .bottom)
        }
    }

    private var ringingBanner: some View {
        HStack(spacing: 8) {
            IconsaxIcon("notification", size: 14)
                .foregroundStyle(.red)
            Text("Ringing...")
                .font(.subheadline.weight(.medium))
            Spacer()
            Button("Stop Ringing") {
                viewModel.stopRinging()
            }
            .controlSize(.small)
            .help("Stop ping ringtone")
        }
    }

    private func devicesSection(isGlass: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Paired Devices")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if viewModel.peers.isEmpty {
                Text("No devices online yet. Open Pairing & Settings to scan the QR code from your Android phone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(viewModel.peers) { peer in
                    DeviceRowView(
                        device: peer,
                        isGlassStyle: isGlass,
                        onPing: { viewModel.sendPing() },
                        onSendFile: {
                            onClosePanel()
                            viewModel.pickAndSendFile()
                        }
                    )
                }
            }
        }
    }

    private func holdToTalkButton(modular: Bool) -> some View {
        let isRec = viewModel.isVoiceRecording
        let label = isRec
            ? "Release (\(viewModel.voiceElapsedSeconds)s)"
            : "Hold to Talk"
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let content = HStack(spacing: 6) {
            Image(systemName: isRec ? "waveform" : "mic.fill")
                .font(.system(size: 13, weight: .semibold))
            Text(label)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(isRec ? Color.white : Color.primary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, modular ? 9 : 7)
        .padding(.horizontal, 8)

        let styled: AnyView = if modular {
            AnyView(
                content
                    .background(isRec ? Color.red : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                    .beamGlassSurface(
                        style: isRec ? .off : glassStyle,
                        tintOpacity: tintOpacity,
                        interactive: true,
                        in: Capsule()
                    )
            )
        } else {
            AnyView(
                content
                    .background(isRec ? Color.red : Color.primary.opacity(0.08), in: shape)
                    .overlay(shape.stroke(isRec ? Color.red.opacity(0.4) : Color.primary.opacity(0.18), lineWidth: 1))
                    .contentShape(shape)
            )
        }

        return styled
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !viewModel.isVoiceRecording {
                            viewModel.startVoiceTalk()
                        }
                    }
                    .onEnded { _ in
                        viewModel.stopAndSendVoiceTalk()
                    }
            )
            .beamTooltip("Hold to speak, release to play on phone")
    }

    private func screenShareRow(modular: Bool) -> some View {
        HStack(spacing: 8) {
            if viewModel.screenShareRole == .sharing {
                actionPill(
                    title: "Stop Screen Share",
                    icon: "close-circle",
                    help: "Stop sharing Mac screen",
                    modular: modular,
                    accentTint: .red.opacity(0.28)
                ) {
                    viewModel.stopScreenShare()
                }
            } else if viewModel.screenShareRole == .viewing {
                actionPill(
                    title: "Open Screen Viewer",
                    icon: "monitor",
                    help: "Open live Android screen viewer",
                    modular: modular,
                    accentTint: .accentColor.opacity(0.28)
                ) {
                    onOpenScreenShare()
                }
            } else {
                actionPill(
                    title: "Share Screen",
                    icon: "monitor",
                    help: "Stream Mac screen & system audio to Android",
                    modular: modular
                ) {
                    viewModel.startScreenShare()
                }

                actionPill(
                    title: "View Android",
                    icon: "mobile",
                    help: "Request your Android phone to share its screen",
                    modular: modular
                ) {
                    viewModel.requestAndroidScreenShare()
                }
            }
        }
    }

    @ViewBuilder
    private func actionPill(
        title: String,
        icon: String,
        help: String,
        modular: Bool,
        accentTint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let label = HStack(spacing: 6) {
            IconsaxIcon(icon, size: 15)
            Text(title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, modular ? 9 : 7)
        .padding(.horizontal, 8)

        if modular {
            Button(action: action) {
                label.contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(help)
            .beamGlassSurface(
                style: glassStyle,
                tintOpacity: tintOpacity,
                interactive: true,
                accentTint: accentTint,
                in: Capsule()
            )
        } else {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            Button(action: action) {
                label
                    .background(accentTint ?? Color.primary.opacity(0.08), in: shape)
                    .overlay(shape.stroke((accentTint ?? Color.primary).opacity(0.18), lineWidth: 1))
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .help(help)
        }
    }

    private var statusColor: Color {
        switch viewModel.connectionState {
        case .connected: return viewModel.peers.isEmpty ? .orange : .green
        case .local: return .green
        case .connecting, .reconnecting: return .yellow
        case .unconfigured, .unpaired, .error: return .red
        }
    }
}

// MARK: - Native macOS 26/27 Liquid Glass Helpers

private struct BeamGlassContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

private extension View {
    @ViewBuilder
    func beamGlassSurface<S: Shape>(
        style: LiquidGlassStyle,
        tintOpacity: Double,
        interactive: Bool,
        accentTint: Color? = nil,
        in shape: S
    ) -> some View {
        switch style {
        case .off:
            self.background(Color(nsColor: .windowBackgroundColor), in: shape)
        case .clear, .regular:
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                let baseGlass: Glass = style == .clear ? .clear : .regular
                let tintedGlass: Glass = {
                    if let accentTint {
                        return baseGlass.tint(accentTint)
                    } else if tintOpacity > 0.001 {
                        return baseGlass.tint(Color(nsColor: .windowBackgroundColor).opacity(tintOpacity))
                    } else {
                        return baseGlass
                    }
                }()
                let finalGlass = interactive ? tintedGlass.interactive() : tintedGlass
                self.glassEffect(finalGlass, in: shape)
            } else {
                self
                    .background(.ultraThinMaterial, in: shape)
                    .background((accentTint ?? Color(nsColor: .windowBackgroundColor).opacity(tintOpacity)), in: shape)
                    .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
            }
            #else
            self
                .background(.ultraThinMaterial, in: shape)
                .background((accentTint ?? Color(nsColor: .windowBackgroundColor).opacity(tintOpacity)), in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
            #endif
        }
    }
}
