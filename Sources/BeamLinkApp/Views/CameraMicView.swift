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
        VStack(spacing: 10) {
            // Live Status Header
            HStack(spacing: 8) {
                Circle()
                    .fill(viewModel.cameraMicRole == .idle ? Color.gray : Color.green)
                    .frame(width: 8, height: 8)
                Text(viewModel.cameraMicStatus)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer()
                if viewModel.remoteCameraTrack != nil {
                    Button("Pop Out") {
                        viewModel.shouldOpenCameraPopout = true
                    }
                    .controlSize(.small)
                }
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
            .padding(.horizontal, 14)
            .padding(.top, 10)

            // Live video preview (when viewing Android camera)
            if let track = viewModel.remoteCameraTrack {
                SimpleRTCVideoView(track: track)
                    .frame(maxWidth: .infinity, minHeight: 190, maxHeight: .infinity)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
            }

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

                Section("System-Wide Mac Virtual Mic") {
                    if let micName = viewModel.virtualMicName {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(micName) — Ready")
                                    .font(.subheadline.weight(.medium))
                                Text("Select “\(micName)” as your Microphone in Zoom, Google Meet, FaceTime, or Discord.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Remove") {
                                viewModel.uninstallVirtualMicDriver()
                            }
                            .controlSize(.small)
                            .disabled(viewModel.isInstallingVirtualMic)
                        }
                    } else {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Install “BeamLink Phone Mic”")
                                    .font(.subheadline.weight(.medium))
                                Text("One-click setup so Zoom, Meet, Discord & FaceTime see your phone as a real Mac mic.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(viewModel.isInstallingVirtualMic ? "Installing…" : "Enable Mac Virtual Mic") {
                                viewModel.installVirtualMicDriver()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(viewModel.isInstallingVirtualMic)
                        }
                    }

                    Toggle("Monitor phone mic on Mac speakers", isOn: $viewModel.monitorPhoneMicOnSpeakers)
                        .font(.caption)
                }

                Section("System-Wide Mac Virtual Webcam (OBS)") {
                    Text("In OBS, add a Browser Source using the URL below, then click Start Virtual Camera.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Button("Copy OBS URL") {
                            viewModel.copyObsFeedURL()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Pop-Out Clean Window") {
                            viewModel.shouldOpenCameraPopout = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(viewModel.isOBSInstalled ? "Open OBS" : "Download OBS (Free)") {
                            viewModel.openOrDownloadOBS()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .onAppear {
            viewModel.refreshVirtualMicStatus()
        }
    }
}

/// Clean, chrome-free floating window displaying only the phone camera feed
/// for OBS Window Capture or picture-in-picture monitoring.
public struct CameraPopoutWindowView: View {
    @ObservedObject var viewModel: AppViewModel

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ZStack {
            Color.black
            if let track = viewModel.remoteCameraTrack {
                SimpleRTCVideoView(track: track)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("Waiting for phone camera…")
                    .foregroundStyle(.white.opacity(0.7))
                    .font(.callout)
            }
        }
    }
}

public struct SimpleRTCVideoView: NSViewRepresentable {
    public let track: RTCVideoTrack

    public init(track: RTCVideoTrack) {
        self.track = track
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> RTCMTLNSVideoView {
        let v = RTCMTLNSVideoView(frame: .zero)
        track.add(v)
        context.coordinator.boundTrack = track
        return v
    }

    public func updateNSView(_ nsView: RTCMTLNSVideoView, context: Context) {
        if context.coordinator.boundTrack !== track {
            context.coordinator.boundTrack?.remove(nsView)
            track.add(nsView)
            context.coordinator.boundTrack = track
        }
    }

    public static func dismantleNSView(_ nsView: RTCMTLNSVideoView, coordinator: Coordinator) {
        coordinator.boundTrack?.remove(nsView)
        coordinator.boundTrack = nil
    }

    public final class Coordinator {
        var boundTrack: RTCVideoTrack?
    }
}
