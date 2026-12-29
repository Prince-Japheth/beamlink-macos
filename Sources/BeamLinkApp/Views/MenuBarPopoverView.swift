import AppKit
import BeamCore
import BeamPlatform
import CoreImage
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
        .frame(width: useModularGlass ? 360 : 340)
            .fixedSize(horizontal: true, vertical: true)
            .padding(32)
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
                HStack(spacing: 8) {
                    Toggle("Auto-sync clipboard", isOn: Binding(
                        get: { viewModel.preferences.autoSyncEnabled },
                        set: { viewModel.toggleAutoSync($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)

                    Spacer(minLength: 4)

                    Toggle("Sync notifications", isOn: Binding(
                        get: { viewModel.preferences.syncNotifications },
                        set: {
                            viewModel.preferences.syncNotifications = $0
                            viewModel.savePreferences()
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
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
                    .help("Open Pairing & Settings")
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
                            .padding(.horizontal, 22)
                            .padding(.vertical, 11)
                            .frame(minHeight: 46)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Quit BeamLink")
                    .beamControlCenterModule(
                        interactive: true,
                        in: Capsule()
                    )
                }
            }
            .background {
                FeatheredControlCenterBackdrop(tintOpacity: tintOpacity)
                    .padding(-26)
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

            HStack(spacing: 8) {
                Toggle("Auto-sync clipboard", isOn: Binding(
                    get: { viewModel.preferences.autoSyncEnabled },
                    set: { viewModel.toggleAutoSync($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.88)

                Spacer(minLength: 4)

                Toggle("Sync notifications", isOn: Binding(
                    get: { viewModel.preferences.syncNotifications },
                    set: {
                        viewModel.preferences.syncNotifications = $0
                        viewModel.savePreferences()
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.88)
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
            .beamTooltip("Hold to speak, release to play on phone")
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
                    .fill(isActive ? activeColor : Color.primary.opacity(0.14))
                    .frame(width: 34, height: 34)
                if let iconsax {
                    IconsaxIcon(iconsax, size: 15)
                        .foregroundStyle(isActive ? Color.white : Color.primary)
                } else if let systemIcon {
                    Image(systemName: systemIcon)
                        .font(.system(size: 15, weight: .semibold))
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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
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
        .help(help)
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

/// Softly feathered behind-window blur/tint backdrop shared across the entire
/// modular Control Center container so individual pills stay pure clear glass.
private struct FeatheredControlCenterBackdrop: NSViewRepresentable {
    let tintOpacity: Double

    func makeNSView(context: Context) -> FeatheredBackdropNSView {
        let view = FeatheredBackdropNSView()
        view.updateTintOpacity(tintOpacity)
        return view
    }

    func updateNSView(_ nsView: FeatheredBackdropNSView, context: Context) {
        nsView.updateTintOpacity(tintOpacity)
    }

    final class FeatheredBackdropNSView: NSVisualEffectView {
        private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        private var lastMaskSize: CGSize = .zero

        override var isFlipped: Bool { true }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            material = .underWindowBackground
            blendingMode = .behindWindow
            state = .active
            wantsLayer = true
            layer?.masksToBounds = false
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        func updateTintOpacity(_ tintOpacity: Double) {
            alphaValue = CGFloat(min(0.90, max(0.35, 0.52 + tintOpacity * 1.05)))
        }

        override func layout() {
            super.layout()
            let size = bounds.size
            guard size.width > 64, size.height > 64 else { return }
            if abs(size.width - lastMaskSize.width) > 0.5 || abs(size.height - lastMaskSize.height) > 0.5 {
                lastMaskSize = size
                maskImage = makeFeatheredMask(size: size)
            }
        }

        private func makeFeatheredMask(size: CGSize) -> NSImage? {
            let w = Int(ceil(size.width))
            let h = Int(ceil(size.height))
            let pad: CGFloat = 26
            let coreRect = CGRect(
                x: pad,
                y: pad,
                width: max(0, CGFloat(w) - pad * 2),
                height: max(0, CGFloat(h) - pad * 2)
            )
            guard coreRect.width > 1, coreRect.height > 1 else { return nil }

            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return nil
            }
            ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
            let path = CGPath(roundedRect: coreRect, cornerWidth: 34, cornerHeight: 34, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fillPath()

            guard let sharp = ctx.makeImage(),
                  let blur = CIFilter(name: "CIGaussianBlur") else {
                return nil
            }
            let input = CIImage(cgImage: sharp)
            blur.setValue(input, forKey: kCIInputImageKey)
            blur.setValue(10.0, forKey: kCIInputRadiusKey)
            let cropRect = CGRect(x: 0, y: 0, width: w, height: h)
            guard let output = blur.outputImage?.cropped(to: cropRect),
                  let cgBlurred = Self.ciContext.createCGImage(output, from: cropRect) else {
                return nil
            }
            let img = NSImage(cgImage: cgBlurred, size: size)
            img.isTemplate = false
            return img
        }
    }
}

private extension View {
    /// Pure crystal-clear Liquid Glass module — blur and tint live on the shared
    /// FeatheredControlCenterBackdrop behind the whole container instead of per pill.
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
