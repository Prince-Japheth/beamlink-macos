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
                Toggle("Liquid Glass popover", isOn: Binding(
                    get: { viewModel.preferences.liquidGlassEnabled },
                    set: { viewModel.preferences.liquidGlassEnabled = $0; viewModel.savePreferences() }
                ))
                Text("Uses macOS native Liquid Glass in the menu bar popover. Turn off for a solid classic background.")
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
                        .help("Pick a folder for received files")
                        Button("Reset") {
                            viewModel.resetDownloadsFolder()
                        }
                        .controlSize(.small)
                        .help("Reset to ~/Downloads/BeamLink")
                    }
                }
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

