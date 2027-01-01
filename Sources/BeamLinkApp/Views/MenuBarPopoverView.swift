import AppKit
import BeamCore
import BeamPlatform
import SwiftUI

public struct MenuBarPopoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var viewModel: AppViewModel
    public var onOpenSettings: () -> Void
    public var onOpenAbout: () -> Void
    public var onOpenScreenShare: () -> Void
    public var onClosePanel: () -> Void
    public var onContentSizeChanged: () -> Void

    public init(
        viewModel: AppViewModel,
        onOpenSettings: @escaping () -> Void = {},
        onOpenAbout: @escaping () -> Void = {},
        onOpenScreenShare: @escaping () -> Void = {},
        onClosePanel: @escaping () -> Void = {},
        onContentSizeChanged: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.onOpenSettings = onOpenSettings
        self.onOpenAbout = onOpenAbout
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
        "\(viewModel.activeTransfers.count)-\(viewModel.recentTransfers.count)-\(viewModel.isRinging)-\(viewModel.isLocalLinkStuck)-\(viewModel.activeCall?.state ?? "none")-\(viewModel.lastFeedback ?? "")-\(viewModel.peers.count)-\(viewModel.screenShareRole)-\(glassStyle.rawValue)-\(useModularGlass)"
    }

    public var body: some View {
        Group {
            if useModularGlass {
                modularControlCenterLayout
            } else {
                unifiedCardLayout
            }
        }
        .frame(width: useModularGlass ? 360 : 340)
            .fixedSize(horizontal: true, vertical: true)
            .padding(
                EdgeInsets(
                    top: useModularGlass ? 12 : 5,
                    leading: useModularGlass ? 28 : 20,
                    bottom: 24,
                    trailing: useModularGlass ? 28 : 20
                )
            )
            .onChange(of: layoutTrigger) { _, _ in
                onContentSizeChanged()
            }
    }

    // MARK: - Floating Control Center Modules (macOS 26/27 Liquid Glass)

    private var modularControlCenterLayout: some View {
        BeamGlassContainer(spacing: 12) {
            VStack(spacing: 12) {
                // Header + Paired Devices squircle module
                VStack(alignment: .leading, spacing: 10) {
                    headerSection
                    Divider()
                    devicesSection(isGlass: true)
                }
                .padding(16)
                .beamControlCenterModule(
                    interactive: false,
                    in: RoundedRectangle(cornerRadius: 28, style: .continuous)
                )

                // Conditional Ringing capsule
                if viewModel.isRinging {
                    ringingBanner
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .beamControlCenterModule(
                            interactive: true,
                            accentTint: .red.opacity(0.30),
                            in: Capsule()
                        )
                }

                // Conditional Incoming / Active Call capsule
                if let call = viewModel.activeCall {
                    callBanner(call)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .beamControlCenterModule(
                            interactive: true,
                            accentTint: (call.state == "ringing" ? Color.green : Color.blue).opacity(0.24),
                            in: Capsule()
                        )
                }

                // 2x3 Thick Control Center Action Capsules
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        controlCenterPill(
                            title: "Send Clip",
                            subtitle: "To phone",
                            iconsax: "clipboard-export",
                            help: "Send current Mac clipboard to paired device"
                        ) {
                            viewModel.sendClipboardNow()
                        }

                        controlCenterPill(
                            title: "Phone Clip",
                            subtitle: "Pull latest",
                            iconsax: "received",
                            help: "Pull the latest clipboard item from your Android phone"
                        ) {
                            viewModel.requestPhoneClipboard()
                        }
                    }

                    HStack(spacing: 10) {
                        controlCenterPill(
                            title: "Send File",
                            subtitle: "Pick media",
                            iconsax: "send-2",
                            help: "Choose a file or media to send"
                        ) {
                            onClosePanel()
                            viewModel.pickAndSendFile()
                        }

                        holdToTalkButton(modular: true)
                    }

                    screenShareRow(modular: true)
                }

                // Auto-sync thick pill (restored full labels side-by-side)
                HStack(spacing: 6) {
                    Toggle("Auto-sync clipboard", isOn: Binding(
                        get: { viewModel.preferences.autoSyncEnabled },
                        set: { viewModel.toggleAutoSync($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11.5, weight: .medium))
                    .fixedSize(horizontal: true, vertical: false)

                    Spacer(minLength: 4)

                    Toggle("Sync notifications", isOn: Binding(
                        get: { viewModel.preferences.syncNotifications },
                        set: {
                            viewModel.preferences.syncNotifications = $0
                            viewModel.savePreferences()
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11.5, weight: .medium))
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 52)
                .beamControlCenterModule(
                    interactive: true,
                    in: Capsule()
                )

                // Conditional Transfers & Feedback squircle module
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
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .beamControlCenterModule(
                        interactive: false,
                        in: RoundedRectangle(cornerRadius: 26, style: .continuous)
                    )
                }

                // Thick Footer Capsules
                HStack(spacing: 10) {
                    Button {
                        onOpenSettings()
                    } label: {
                        HStack(spacing: 6) {
                            IconsaxIcon("setting-2", size: 14)
                            Text("Pairing & Settings")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .padding(.vertical, 11)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .beamControlCenterModule(
                        interactive: true,
                        in: Capsule()
                    )

                    Button {
                        onOpenAbout()
                    } label: {
                        Text("About")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .frame(minHeight: 46)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .beamControlCenterModule(
                        interactive: true,
                        in: Capsule()
                    )

                    Button {
                        NSApplication.shared.terminate(nil)
                    } label: {
                        Text("Quit")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .frame(minHeight: 46)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .beamControlCenterModule(
                        interactive: true,
                        in: Capsule()
                    )
                }
            }
            .background {
                RealBehindWindowBlur(
                    cornerRadius: 36,
                    material: .hudWindow
                )
                .padding(-12)
                .allowsHitTesting(false)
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

            if let call = viewModel.activeCall {
                callBanner(call)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background((call.state == "ringing" ? Color.green : Color.blue).opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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

            HStack(spacing: 6) {
                Toggle("Auto-sync clipboard", isOn: Binding(
                    get: { viewModel.preferences.autoSyncEnabled },
                    set: { viewModel.toggleAutoSync($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 11.5, weight: .medium))
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 4)

                Toggle("Sync notifications", isOn: Binding(
                    get: { viewModel.preferences.syncNotifications },
                    set: {
                        viewModel.preferences.syncNotifications = $0
                        viewModel.savePreferences()
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 11.5, weight: .medium))
                .fixedSize(horizontal: true, vertical: false)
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
                Button("About") {
                    onOpenAbout()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                Text("•")
                    .foregroundStyle(.tertiary)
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
        }
    }

    private func callBanner(_ call: CallStatePayload) -> some View {
        let label = call.contactName?.isEmpty == false ? call.contactName! : (call.number.isEmpty ? "Unknown Caller" : call.number)
        return HStack(spacing: 8) {
            Image(systemName: call.state == "ringing" ? "phone.arrow.down.left.fill" : "phone.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(call.state == "ringing" ? .green : .blue)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(call.state == "ringing" ? "Incoming call" : "On call")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if call.state == "ringing" {
                Button("Answer") {
                    viewModel.sendCallAction("answer")
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.mini)
                Button("Decline") {
                    viewModel.sendCallAction("reject")
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .controlSize(.mini)
            } else {
                Button("End") {
                    viewModel.sendCallAction("hangup")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.mini)
            }
        }
    }

    private func devicesSection(isGlass: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Paired Devices")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if viewModel.isLocalLinkStuck {
                Text(AppViewModel.stuckLinkMessage)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Button(viewModel.isRestartingWiFi ? "Restarting Wi-Fi..." : "Restart Wi-Fi") {
                    viewModel.restartWiFi()
                }
                .controlSize(.small)
                .disabled(viewModel.isRestartingWiFi)
            } else if viewModel.peers.isEmpty {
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
        let styled: AnyView
        if modular {
            styled = AnyView(
                controlCenterPillContent(
                    title: isRec ? "Release" : "Hold to Talk",
                    subtitle: isRec ? "\(viewModel.voiceElapsedSeconds)s" : "Hold & speak",
                    iconsax: nil,
                    systemIcon: isRec ? "waveform" : "mic.fill",
                    isActive: isRec,
                    activeColor: .red
                )
                .beamControlCenterModule(
                    interactive: true,
                    accentTint: isRec ? Color.red.opacity(0.24) : nil,
                    in: Capsule()
                )
            )
        } else {
            let label = isRec
                ? "Release (\(viewModel.voiceElapsedSeconds)s)"
                : "Hold to Talk"
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            styled = AnyView(
                HStack(spacing: 6) {
                    Image(systemName: isRec ? "waveform" : "mic.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text(label)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                }
                .foregroundStyle(isRec ? Color.white : Color.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .padding(.horizontal, 8)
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
    }

    private func screenShareRow(modular: Bool) -> some View {
        HStack(spacing: modular ? 10 : 8) {
            if viewModel.screenShareRole == .sharing {
                if modular {
                    controlCenterPill(
                        title: "Stop Share",
                        subtitle: "Streaming",
                        iconsax: "close-circle",
                        help: "Stop sharing Mac screen",
                        isActive: true,
                        activeColor: .red
                    ) {
                        viewModel.stopScreenShare()
                    }
                } else {
                    actionPill(
                        title: "Stop Screen Share",
                        icon: "close-circle",
                        help: "Stop sharing Mac screen",
                        modular: false,
                        accentTint: .red.opacity(0.28)
                    ) {
                        viewModel.stopScreenShare()
                    }
                }
            } else if viewModel.screenShareRole == .viewing {
                if modular {
                    controlCenterPill(
                        title: "Open Viewer",
                        subtitle: "Live now",
                        iconsax: "monitor",
                        help: "Open live Android screen viewer",
                        isActive: true,
                        activeColor: .accentColor
                    ) {
                        onOpenScreenShare()
                    }
                } else {
                    actionPill(
                        title: "Open Screen Viewer",
                        icon: "monitor",
                        help: "Open live Android screen viewer",
                        modular: false,
                        accentTint: .accentColor.opacity(0.28)
                    ) {
                        onOpenScreenShare()
                    }
                }
            } else {
                if modular {
                    controlCenterPill(
                        title: "Share Screen",
                        subtitle: "Mac → Phone",
                        iconsax: "monitor",
                        help: "Stream Mac screen & system audio to Android"
                    ) {
                        viewModel.startScreenShare()
                    }

                    controlCenterPill(
                        title: "View Phone",
                        subtitle: "Phone → Mac",
                        iconsax: "mobile",
                        help: "Request your Android phone to share its screen"
                    ) {
                        viewModel.requestAndroidScreenShare()
                    }
                } else {
                    actionPill(
                        title: "Share Screen",
                        icon: "monitor",
                        help: "Stream Mac screen & system audio to Android",
                        modular: false
                    ) {
                        viewModel.startScreenShare()
                    }

                    actionPill(
                        title: "View Android",
                        icon: "mobile",
                        help: "Request your Android phone to share its screen",
                        modular: false
                    ) {
                        viewModel.requestAndroidScreenShare()
                    }
                }
            }
        }
    }

    private func controlCenterPillContent(
        title: String,
        subtitle: String,
        iconsax: String?,
        systemIcon: String? = nil,
        isActive: Bool = false,
        activeColor: Color = .accentColor
    ) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(isActive ? activeColor : Color.primary.opacity(0.16))
                    .frame(width: 44, height: 44)
                if let iconsax {
                    IconsaxIcon(iconsax, size: 19)
                        .foregroundStyle(isActive ? Color.white : Color.primary)
                } else if let systemIcon {
                    Image(systemName: systemIcon)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(isActive ? Color.white : Color.primary)
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Capsule())
    }

    private func controlCenterPill(
        title: String,
        subtitle: String,
        iconsax: String?,
        systemIcon: String? = nil,
        help: String,
        isActive: Bool = false,
        activeColor: Color = .accentColor,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            controlCenterPillContent(
                title: title,
                subtitle: subtitle,
                iconsax: iconsax,
                systemIcon: systemIcon,
                isActive: isActive,
                activeColor: activeColor
            )
        }
        .buttonStyle(.plain)
        .beamControlCenterModule(
            interactive: true,
            accentTint: isActive ? activeColor.opacity(0.24) : nil,
            in: Capsule()
        )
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

/// Genuine macOS WindowServer behind-window blur.
/// `alphaValue` MUST stay 1.0 — setting alpha < 1.0 disables WindowServer's live blur pass.
private struct RealBehindWindowBlur: NSViewRepresentable {
    let cornerRadius: CGFloat
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = material
        view.state = .active
        view.alphaValue = 1.0
        view.wantsLayer = true
        view.layer?.backgroundColor = nil
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.alphaValue = 1.0
        view.layer?.cornerRadius = cornerRadius
    }
}

private extension View {
    /// Pure crystal-clear Liquid Glass module — blur and tint live on the shared
    /// feathered backdrop behind the whole container instead of per pill.
    @ViewBuilder
    func beamControlCenterModule<S: Shape>(
        interactive: Bool,
        accentTint: Color? = nil,
        in shape: S
    ) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let baseGlass: Glass = accentTint.map { Glass.clear.tint($0) } ?? Glass.clear
            let glass = interactive ? baseGlass.interactive() : baseGlass
            self.glassEffect(glass, in: shape)
        } else {
            self
                .background(accentTint ?? Color.primary.opacity(0.08), in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
                .clipShape(shape)
        }
        #else
        self
            .background(accentTint ?? Color.primary.opacity(0.08), in: shape)
            .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
            .clipShape(shape)
        #endif
    }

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
        case .clear:
            let tintColor = accentTint ?? Color(nsColor: .windowBackgroundColor).opacity(tintOpacity)
            let hasTint = accentTint != nil || tintOpacity > 0.001
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                let glass: Glass = interactive ? Glass.clear.interactive() : Glass.clear
                if hasTint {
                    self
                        .background(tintColor, in: shape)
                        .clipShape(shape)
                        .glassEffect(glass, in: shape)
                } else {
                    self.glassEffect(glass, in: shape)
                }
            } else {
                self
                    .background(.ultraThinMaterial, in: shape)
                    .background(tintColor, in: shape)
                    .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
            }
            #else
            self
                .background(.ultraThinMaterial, in: shape)
                .background(tintColor, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
            #endif
        case .regular:
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                let baseGlass: Glass = .regular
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
