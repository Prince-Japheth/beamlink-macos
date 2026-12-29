import BeamCore
import SwiftUI

/// Controls the paired Android phone over encrypted LAN/relay (no screen share required):
/// Media playback & volume, remote keyboard, Back/Home/Recents, and touchpad tap/swipe.
public struct RemoteControlView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var textDraft = ""
    @State private var lastDrag: CGSize = .zero

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if viewModel.peers.isEmpty {
                    Text("Connect your Android phone first to send remote commands.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }

                // Media & Volume
                GroupBox("Media & Volume") {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            controlButton("Previous") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "media", key: "previous"))
                            }
                            controlButton("Play / Pause") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "media", key: "play_pause"))
                            }
                            controlButton("Next") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "media", key: "next"))
                            }
                        }
                        HStack(spacing: 8) {
                            controlButton("Vol -") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "media", key: "volume_down"))
                            }
                            controlButton("Mute") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "media", key: "mute"))
                            }
                            controlButton("Vol +") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "media", key: "volume_up"))
                            }
                        }
                    }
                    .padding(6)
                }

                // Navigation & Touchpad
                GroupBox("Navigation & Touchpad") {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            controlButton("Back") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "nav", key: "back"))
                            }
                            controlButton("Home") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "nav", key: "home"))
                            }
                            controlButton("Recents") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "nav", key: "recents"))
                            }
                        }

                        ZStack {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(Color(nsColor: .controlBackgroundColor))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                                )
                            Text("Drag to scroll/swipe Android • Click to tap center")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(height: 120)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            viewModel.sendRemoteCommand(RemoteControlEvent(kind: "tap", x: 0.5, y: 0.5))
                        }
                        .gesture(
                            DragGesture(minimumDistance: 6)
                                .onChanged { value in
                                    let dx = value.translation.width - lastDrag.width
                                    let dy = value.translation.height - lastDrag.height
                                    lastDrag = value.translation
                                    if abs(dx) > 4 || abs(dy) > 4 {
                                        viewModel.sendRemoteCommand(
                                            RemoteControlEvent(kind: "cursor_delta", dx: dx, dy: dy)
                                        )
                                    }
                                }
                                .onEnded { _ in
                                    lastDrag = .zero
                                }
                        )

                        HStack(spacing: 8) {
                            controlButton("Scroll Up") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "scroll", dy: 20))
                            }
                            controlButton("Scroll Down") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "scroll", dy: -20))
                            }
                        }
                    }
                    .padding(6)
                }

                // Remote Keyboard
                GroupBox("Keyboard") {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("Type text to send to Android...", text: $textDraft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { sendText() }
                            Button("Send") { sendText() }
                                .disabled(textDraft.isEmpty)
                        }
                        HStack(spacing: 6) {
                            controlButton("←") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "key", key: "left"))
                            }
                            controlButton("↑") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "key", key: "up"))
                            }
                            controlButton("↓") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "key", key: "down"))
                            }
                            controlButton("→") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "key", key: "right"))
                            }
                        }
                        HStack(spacing: 6) {
                            controlButton("Space") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "key", key: "space"))
                            }
                            controlButton("Backspace") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "key", key: "backspace"))
                            }
                            controlButton("Enter") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "key", key: "return"))
                            }
                            controlButton("Esc / Back") {
                                viewModel.sendRemoteCommand(RemoteControlEvent(kind: "key", key: "escape"))
                            }
                        }
                    }
                    .padding(6)
                }
            }
            .padding(16)
        }
    }

    private func sendText() {
        let text = textDraft
        guard !text.isEmpty else { return }
        viewModel.sendRemoteCommand(RemoteControlEvent(kind: "text", text: text))
        textDraft = ""
    }

    private func controlButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }
}

