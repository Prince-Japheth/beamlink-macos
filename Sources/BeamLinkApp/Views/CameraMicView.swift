import BeamCore
import BeamPlatform
import SwiftUI
@preconcurrency import WebRTC

public struct CameraMicView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var phoneFacing: String = "back"

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 12) {
            // Status Header
            HStack(spacing: 8) {
                Circle()
                    .fill(viewModel.cameraMicRole == .idle ? Color.gray : Color.green)
                    .frame(width: 8, height: 8)
                Text(viewModel.cameraMicStatus)
                    .font(.subheadline.weight(.medium))
                Spacer()
                if viewModel.cameraMicRole != .idle {
                    Button(viewModel.isCameraMicMuted ? "Unmute" : "Mute") {
                        viewModel.toggleCameraMicMute()
                    }
                    .controlSize(.small)
                    Button("Stop", role: .destructive) {
                        viewModel.stopCameraMic()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            // Live video preview (when viewing Android camera)
            if let track = viewModel.remoteCameraTrack {
                SimpleRTCVideoView(track: track)
                    .frame(maxWidth: .infinity, minHeight: 210, maxHeight: .infinity)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 12)
            } else {
                Form {
                    Section("Use Phone Camera / Mic on Mac") {
                        Picker("Phone Camera", selection: $phoneFacing) {
                            Text("Back").tag("back")
                            Text("Front").tag("front")
                        }
                        .pickerStyle(.segmented)

                        HStack(spacing: 8) {
                            Button("Camera + Mic") {
                                viewModel.requestPhoneCameraMic(mode: "both", facing: phoneFacing)
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Camera Only") {
                                viewModel.requestPhoneCameraMic(mode: "camera", facing: phoneFacing)
                            }
                            .buttonStyle(.bordered)
                            Button("Mic Only") {
                                viewModel.requestPhoneCameraMic(mode: "mic", facing: phoneFacing)
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    Section("Use Mac Camera / Mic on Phone") {
                        HStack(spacing: 8) {
                            Button("Camera + Mic") {
                                viewModel.startMacCameraMic(mode: "both")
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Camera Only") {
                                viewModel.startMacCameraMic(mode: "camera")
                            }
                            .buttonStyle(.bordered)
                            Button("Mic Only") {
                                viewModel.startMacCameraMic(mode: "mic")
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    Section {
                        Text("Live two-way P2P WebRTC video & audio. To expose this feed as a system webcam/mic inside Zoom or Meet, route it via OBS Virtual Camera or BlackHole.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .formStyle(.grouped)
            }
        }
    }
}

private struct SimpleRTCVideoView: NSViewRepresentable {
    let track: RTCVideoTrack

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> RTCMTLNSVideoView {
        let v = RTCMTLNSVideoView(frame: .zero)
        track.add(v)
        context.coordinator.boundTrack = track
        return v
    }

    func updateNSView(_ nsView: RTCMTLNSVideoView, context: Context) {
        if context.coordinator.boundTrack !== track {
            context.coordinator.boundTrack?.remove(nsView)
            track.add(nsView)
            context.coordinator.boundTrack = track
        }
    }

    static func dismantleNSView(_ nsView: RTCMTLNSVideoView, coordinator: Coordinator) {
        coordinator.boundTrack?.remove(nsView)
        coordinator.boundTrack = nil
    }

    final class Coordinator {
        var boundTrack: RTCVideoTrack?
    }
}

