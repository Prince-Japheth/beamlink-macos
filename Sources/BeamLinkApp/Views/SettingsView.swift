import BeamCore
import BeamPlatform
import SwiftUI

public struct SettingsWindowView: View {
    @ObservedObject var viewModel: AppViewModel

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        TabView {
            PairingView(viewModel: viewModel)
                .tabItem {
                    HStack(spacing: 4) {
                        IconsaxIcon("scan-barcode", size: 14)
                        Text("Pairing")
                    }
                }

            RemoteControlView(viewModel: viewModel)
                .tabItem {
                    HStack(spacing: 4) {
                        IconsaxIcon("monitor", size: 14)
                        Text("Remote")
                    }
                }

            RemoteFileBrowserView(viewModel: viewModel)
                .tabItem {
                    HStack(spacing: 4) {
                        IconsaxIcon("folder-open", size: 14)
                        Text("Files")
                    }
                }

            ClipboardTabView(viewModel: viewModel)
                .tabItem {
                    HStack(spacing: 4) {
                        IconsaxIcon("clipboard-text", size: 14)
                        Text("Clipboard")
                    }
                }

            CallsSmsView(viewModel: viewModel)
                .tabItem {
                    HStack(spacing: 4) {
                        IconsaxIcon("call", size: 14)
                        Text("Calls & SMS")
                    }
                }

            CameraMicView(viewModel: viewModel)
                .tabItem {
                    HStack(spacing: 4) {
                        IconsaxIcon("video", size: 14)
                        Text("Camera & Mic")
                    }
                }

            SettingsView(viewModel: viewModel)
                .tabItem {
                    HStack(spacing: 4) {
                        IconsaxIcon("setting-2", size: 14)
                        Text("Settings")
                    }
                }
        }
    }
}

public struct SettingsView: View {
    @ObservedObject var viewModel: AppViewModel

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        Form {
            Section("Supabase Realtime Relay") {
                TextField("Project URL (https://...supabase.co)", text: $viewModel.supabaseURLText)
                SecureField("Publishable Key (sb_publishable_...)", text: $viewModel.publishableKeyText)
                HStack {
                    Button("Save & Reconnect") {
                        viewModel.saveSupabaseConfig()
                    }
                    Spacer()
                    Text(viewModel.connectionState.rawValue)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Appearance") {
                Picker("Liquid Glass style", selection: Binding(
                    get: { viewModel.preferences.liquidGlassStyle },
                    set: { newStyle in
                        viewModel.preferences.liquidGlassStyle = newStyle
                        viewModel.preferences.liquidGlassEnabled = newStyle != .off
                        viewModel.savePreferences()
                    }
                )) {
                    ForEach(LiquidGlassStyle.allCases, id: \.self) { style in
                        Text(style.displayName).tag(style)
                    }
                }

                if viewModel.preferences.liquidGlassStyle != .off {
                    Toggle("Floating Control Center modules", isOn: Binding(
                        get: { viewModel.preferences.liquidGlassModularLayout },
                        set: { enabled in
                            viewModel.preferences.liquidGlassModularLayout = enabled
                            viewModel.preferences.liquidGlassStyle = enabled ? .clear : .regular
                            viewModel.savePreferences()
                        }
                    ))

                    LabeledContent("Glass tint (\(Int((viewModel.preferences.liquidGlassTintOpacity * 100).rounded()))%)") {
                        Slider(
                            value: Binding(
                                get: { viewModel.preferences.liquidGlassTintOpacity },
                                set: {
                                    viewModel.preferences.liquidGlassTintOpacity = $0
                                    viewModel.savePreferences()
                                }
                            ),
                            in: 0.0...0.35,
                            step: 0.05
                        )
                        .frame(maxWidth: 200)
                    }
                }

                Text("Native macOS Liquid Glass requires macOS 26 or later (falls back to frosted material on older macOS).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Clipboard Auto-Sync") {
                Toggle("Enable auto-sync", isOn: Binding(
                    get: { viewModel.preferences.autoSyncEnabled },
                    set: { viewModel.preferences.autoSyncEnabled = $0; viewModel.savePreferences() }
                ))
                Toggle("Sync text", isOn: Binding(
                    get: { viewModel.preferences.syncText },
                    set: { viewModel.preferences.syncText = $0; viewModel.savePreferences() }
                ))
                Toggle("Sync images", isOn: Binding(
                    get: { viewModel.preferences.syncImages },
                    set: { viewModel.preferences.syncImages = $0; viewModel.savePreferences() }
                ))
                Toggle("Sync copied files", isOn: Binding(
                    get: { viewModel.preferences.syncFiles },
                    set: { viewModel.preferences.syncFiles = $0; viewModel.savePreferences() }
                ))
                Toggle("Sync phone notifications", isOn: Binding(
                    get: { viewModel.preferences.syncNotifications },
                    set: { viewModel.preferences.syncNotifications = $0; viewModel.savePreferences() }
                ))
                Stepper(
                    "Max auto-sync file size: \(viewModel.preferences.maxAutoSyncMB) MB",
                    value: Binding(
                        get: { viewModel.preferences.maxAutoSyncMB },
                        set: { viewModel.preferences.maxAutoSyncMB = $0; viewModel.savePreferences() }
                    ),
                    in: 1...100
                )
            }

            Section("Screen Share TURN Relay (Optional)") {
                TextField("TURN URL (turn:host:3478)", text: Binding(
                    get: { viewModel.preferences.turnUrl },
                    set: { viewModel.preferences.turnUrl = $0; viewModel.savePreferences() }
                ))
                TextField("TURN Username", text: Binding(
                    get: { viewModel.preferences.turnUsername },
                    set: { viewModel.preferences.turnUsername = $0; viewModel.savePreferences() }
                ))
                SecureField("TURN Password", text: Binding(
                    get: { viewModel.preferences.turnPassword },
                    set: { viewModel.preferences.turnPassword = $0; viewModel.savePreferences() }
                ))
            }

            Section("Screen Share Limitations") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Enforced by macOS and Android for security and power management:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Label("Sleep & lock: Capture pauses while either device sleeps or locks, and remote input is blocked until unlocked.", systemImage: "lock.fill")
                    Label("Display off / lid closed: macOS suspends capture without an external or virtual display.", systemImage: "display")
                    Label("Protected apps: Android blanks banking, password, DRM, and view-once apps (FLAG_SECURE).", systemImage: "eye.slash")
                    Label("Android 14+ prompt: Each phone screen share requires tapping “Start now”.", systemImage: "checkmark.shield")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 2)
            }

            Section("Storage & Startup") {
                LabeledContent("Downloads folder") {
                    HStack(spacing: 6) {
                        Text(viewModel.preferences.downloadsFolderPath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(viewModel.preferences.downloadsFolderPath)
                        Button("Choose…") {
                            viewModel.chooseDownloadsFolder()
                        }
                        .controlSize(.small)
                        Button("Reset") {
                            viewModel.resetDownloadsFolder()
                        }
                        .controlSize(.small)
                    }
                }
                LabeledContent("Remote file access") {
                    HStack(spacing: 6) {
                        Button("Grant All Folders") {
                            viewModel.requestAllFolderPermissions()
                        }
                        .controlSize(.small)
                        Button("Privacy Settings") {
                            viewModel.openFilesPrivacySettings()
                        }
                        .controlSize(.small)
                    }
                }
                Text("Pre-grant Downloads, Desktop, Documents, Pictures, and Movies so your phone can browse them anytime.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Launch at login", isOn: Binding(
                    get: { viewModel.launchAtLogin },
                    set: { viewModel.setLaunchAtLogin($0) }
                ))
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }
}

