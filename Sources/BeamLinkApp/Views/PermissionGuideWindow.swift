import AppKit
import SwiftUI

public enum PermissionGuideKind {
    case accessibility
    case screenRecording
    case filesAndFolders

    var title: String {
        switch self {
        case .accessibility:
            return "Allow BeamLink to control your Mac"
        case .screenRecording:
            return "Allow BeamLink to share your screen"
        case .filesAndFolders:
            return "Allow BeamLink to browse your folders"
        }
    }

    var settingsPath: String {
        switch self {
        case .accessibility:
            return "Privacy & Security  ›  Accessibility"
        case .screenRecording:
            return "Privacy & Security  ›  Screen & System Audio Recording"
        case .filesAndFolders:
            return "Privacy & Security  ›  Files and Folders"
        }
    }

    var action: String {
        switch self {
        case .accessibility:
            return "Turn on BeamLink. If it is not listed, drag the app below into the list, then turn it on."
        case .screenRecording:
            return "Turn on BeamLink in the list. macOS may ask you to quit and reopen the app."
        case .filesAndFolders:
            return "Allow the folders you want BeamLink to browse. You can grant access to specific folders as you use the app, too."
        }
    }

    var symbol: String {
        switch self {
        case .accessibility: return "hand.raised.fingers.spread"
        case .screenRecording: return "record.circle"
        case .filesAndFolders: return "folder"
        }
    }
}

private struct PermissionGuideView: View {
    let kind: PermissionGuideKind
    let onDismiss: () -> Void

    private var appIcon: NSImage {
        NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 36, height: 36)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 11))

                VStack(alignment: .leading, spacing: 4) {
                    Text(kind.title)
                        .font(.headline)
                    Text("System Settings is open to the right place.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(.quaternary, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close permission guide")
            }

            VStack(alignment: .leading, spacing: 10) {
                Label(kind.settingsPath, systemImage: "gearshape")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Text(kind.action)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if kind == .accessibility {
                HStack(spacing: 10) {
                    Image(nsImage: appIcon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("BeamLink")
                            .font(.subheadline.weight(.semibold))
                        Text("Drag into the app list")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Image(systemName: "arrow.up.left")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.tint)
                }
                .padding(10)
                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                .onDrag {
                    NSItemProvider(object: Bundle.main.bundleURL as NSURL)
                }
                .accessibilityHint("Drag BeamLink into the Accessibility app list in System Settings")
            }

            HStack {
                Spacer()
                Button("Got it", action: onDismiss)
                    .keyboardShortcut(.return, modifiers: [])
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 380)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        }
    }
}

@MainActor
final class PermissionGuideWindowController {
    private var panel: NSPanel?

    func show(_ kind: PermissionGuideKind) {
        let hosting = NSHostingController(rootView: PermissionGuideView(kind: kind) { [weak self] in
            self?.close()
        })

        let panel = NSPanel(contentViewController: hosting)
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isMovableByWindowBackground = true
        panel.setContentSize(NSSize(width: 380, height: 224))
        panel.center()
        panel.orderFrontRegardless()
        self.panel?.close()
        self.panel = panel
    }

    func close() {
        panel?.close()
        panel = nil
    }
}
