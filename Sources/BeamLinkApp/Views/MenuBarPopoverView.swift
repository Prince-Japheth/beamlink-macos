import BeamCore
import BeamPlatform
import SwiftUI

public struct MenuBarPopoverView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.openWindow) private var openWindow

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            if viewModel.isRinging {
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
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            Divider()
            devicesSection
            Divider()
            quickActionsSection
            screenShareSection
            Toggle("Auto-sync clipboard", isOn: Binding(
                get: { viewModel.preferences.autoSyncEnabled },
                set: { viewModel.toggleAutoSync($0) }
            ))
            .toggleStyle(.switch)
            .font(.subheadline)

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
            footerSection
        }
        .padding(14)
        .frame(width: 340)
        .fixedSize(horizontal: true, vertical: true)
        .background(
            viewModel.preferences.liquidGlassEnabled
                ? AnyShapeStyle(Color.clear)
                : AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
        )
        .background(
            PopoverAutoResizer(
                trigger: "\(viewModel.activeTransfers.count)-\(viewModel.recentTransfers.count)-\(viewModel.isRinging)-\(viewModel.lastFeedback ?? "")-\(viewModel.peers.count)"
            )
        )
        .onChange(of: viewModel.shouldOpenScreenShareWindow) { _, shouldOpen in
            if shouldOpen {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "screen-share")
                viewModel.shouldOpenScreenShareWindow = false
            }
        }
    }

    private func glassButtonBackground(cornerRadius: CGFloat = 8) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.clear)
            .beamInteractiveGlass(cornerRadius: cornerRadius)
    }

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
                IconsaxIcon("refresh", size: 15)
            }
            .buttonStyle(.borderless)
            .help("Reconnect")
        }
    }

    private var devicesSection: some View {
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
                        onPing: { viewModel.sendPing() },
                        onSendFile: { viewModel.pickAndSendFile() }
                    )
                }
            }
        }
    }

    private var quickActionsSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    viewModel.sendClipboardNow()
                } label: {
                    HStack(spacing: 6) {
                        IconsaxIcon("clipboard-export", size: 15)
                        Text("Send Clipboard")
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.09))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Send current Mac clipboard to paired device")

                Button {
                    viewModel.requestPhoneClipboard()
                } label: {
                    HStack(spacing: 6) {
                        IconsaxIcon("received", size: 15)
                        Text("Get Phone Clip")
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.09))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Pull the latest clipboard item from your Android phone")
            }

            Button {
                viewModel.pickAndSendFile()
            } label: {
                HStack(spacing: 6) {
                    IconsaxIcon("send-2", size: 15)
                    Text("Send File")
                        .font(.subheadline.weight(.medium))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Choose a file or media to send")
        }
    }

    private var screenShareSection: some View {
        HStack(spacing: 8) {
            if viewModel.screenShareRole == .sharing {
                Button {
                    viewModel.stopScreenShare()
                } label: {
                    HStack(spacing: 6) {
                        IconsaxIcon("close-circle", size: 15)
                        Text("Stop Screen Share")
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.red.opacity(0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.red.opacity(0.35), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Stop sharing Mac screen")
            } else if viewModel.screenShareRole == .viewing {
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "screen-share")
                } label: {
                    HStack(spacing: 6) {
                        IconsaxIcon("monitor", size: 15)
                        Text("Open Screen Viewer")
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.accentColor.opacity(0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.accentColor.opacity(0.35), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Open live Android screen viewer")
            } else {
                Button {
                    viewModel.startScreenShare()
                } label: {
                    HStack(spacing: 6) {
                        IconsaxIcon("monitor", size: 15)
                        Text("Share Screen")
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.09))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Stream Mac screen & system audio to Android")

                Button {
                    viewModel.requestAndroidScreenShare()
                } label: {
                    HStack(spacing: 6) {
                        IconsaxIcon("mobile", size: 15)
                        Text("View Android")
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.09))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Request your Android phone to share its screen")
            }
        }
    }

    private var footerSection: some View {
        HStack {
            Button("Pairing & Settings") {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "settings")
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

    private var statusColor: Color {
        switch viewModel.connectionState {
        case .connected: return viewModel.peers.isEmpty ? .orange : .green
        case .local: return .green
        case .connecting, .reconnecting: return .yellow
        case .unconfigured, .unpaired, .error: return .red
        }
    }
}

private struct PopoverAutoResizer: NSViewRepresentable {
    let trigger: String

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            guard let nsView,
                  let window = nsView.window,
                  let contentView = window.contentView else { return }
            configureWindow(window)
            contentView.layoutSubtreeIfNeeded()
            let targetHeight = max(120, ceil(contentView.fittingSize.height))
            var frame = window.frame
            if abs(frame.height - targetHeight) > 0.5 {
                // Anchor top edge to the menu bar so the popover shrinks cleanly from the bottom.
                let topY = frame.maxY
                frame.size.height = targetHeight
                frame.origin.y = topY - targetHeight
                window.setFrame(frame, display: true, animate: false)
            }
        }
    }

    private func configureWindow(_ window: NSWindow) {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView?.wantsLayer = true
        window.contentView?.layer?.cornerRadius = 22
        window.contentView?.layer?.cornerCurve = .continuous
        window.contentView?.layer?.masksToBounds = true
        if let frameView = window.contentView?.superview {
            frameView.wantsLayer = true
            frameView.layer?.backgroundColor = NSColor.clear.cgColor
            frameView.layer?.cornerRadius = 22
            frameView.layer?.cornerCurve = .continuous
            frameView.layer?.masksToBounds = true
        }
    }
}

private struct PopoverWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            configure(view?.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            configure(nsView?.window)
        }
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView?.wantsLayer = true
        window.contentView?.layer?.cornerRadius = 14
        window.contentView?.layer?.masksToBounds = true
        if let frameView = window.contentView?.superview {
            frameView.wantsLayer = true
            frameView.layer?.backgroundColor = NSColor.clear.cgColor
            frameView.layer?.cornerRadius = 16
            frameView.layer?.masksToBounds = true
        }
    }
}

private extension View {
    @ViewBuilder
    func beamLiquidGlass(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
        }
        #else
        self
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
        #endif
    }

    @ViewBuilder
    func beamInteractiveGlass(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: shape)
        } else {
            self
                .background(Color.primary.opacity(0.08), in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
        }
        #else
        self
            .background(Color.primary.opacity(0.08), in: shape)
            .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
        #endif
    }
}

