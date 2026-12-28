import AppKit
import BeamPlatform
import SwiftUI
import WebRTC

public struct ScreenShareViewerWindow: View {
    @ObservedObject var viewModel: AppViewModel

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Circle()
                    .fill(viewModel.screenShareRole == .idle ? Color.gray : Color.green)
                    .frame(width: 8, height: 8)
                Text(viewModel.screenShareStatus)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button {
                    viewModel.toggleRemoteAudioMute()
                } label: {
                    Text(viewModel.isRemoteAudioMuted ? "Unmute" : "Mute")
                }
                .controlSize(.small)
                .help(viewModel.isRemoteAudioMuted ? "Unmute device audio" : "Mute device audio")

                Button("Stop", role: .destructive) {
                    viewModel.stopScreenShare()
                }
                .controlSize(.small)
                .help("Stop screen share session")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            if let track = viewModel.remoteVideoTrack {
                RTCVideoViewWrapper(videoTrack: track)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
            } else {
                VStack(spacing: 8) {
                    IconsaxIcon("monitor", size: 32)
                        .foregroundStyle(.secondary)
                    Text(viewModel.screenShareRole == .sharing
                         ? "Sharing your Mac screen to Android"
                         : "Waiting for remote video stream...")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.92))
            }
        }
        .frame(minWidth: 420, minHeight: 520)
    }
}

private struct RTCVideoViewWrapper: NSViewRepresentable {
    let videoTrack: RTCVideoTrack

    func makeNSView(context: Context) -> RTCMTLNSVideoView {
        let view = RTCMTLNSVideoView()
        videoTrack.add(view)
        context.coordinator.currentTrack = videoTrack
        return view
    }

    func updateNSView(_ nsView: RTCMTLNSVideoView, context: Context) {
        if context.coordinator.currentTrack !== videoTrack {
            context.coordinator.currentTrack?.remove(nsView)
            videoTrack.add(nsView)
            context.coordinator.currentTrack = videoTrack
        }
    }

    static func dismantleNSView(_ nsView: RTCMTLNSVideoView, coordinator: Coordinator) {
        coordinator.currentTrack?.remove(nsView)
        coordinator.currentTrack = nil
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var currentTrack: RTCVideoTrack?
    }
}

