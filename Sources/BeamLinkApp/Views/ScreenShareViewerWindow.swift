import AppKit
import BeamCore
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
                if viewModel.screenShareRole == .viewing {
                    Text("Click or drag to control Android")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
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
                InteractiveRTCVideoView(videoTrack: track) { event in
                    viewModel.sendRemoteControl(event)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
            } else {
                VStack(spacing: 8) {
                    IconsaxIcon("monitor", size: 32)
                        .foregroundStyle(.secondary)
                    Text(viewModel.screenShareRole == .sharing
                         ? "Sharing your Mac screen to Android (remote control active)"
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

private final class ControllableVideoContainer: NSView {
    let videoView = RTCMTLNSVideoView()
    var onControl: ((RemoteControlEvent) -> Void)?
    private var dragStart: CGPoint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        videoView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(videoView)
        NSLayoutConstraint.activate([
            videoView.leadingAnchor.constraint(equalTo: leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: trailingAnchor),
            videoView.topAnchor.constraint(equalTo: topAnchor),
            videoView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func normalizedPoint(for event: NSEvent) -> (Double, Double) {
        let loc = convert(event.locationInWindow, from: nil)
        let w = max(1.0, bounds.width)
        let h = max(1.0, bounds.height)
        let nx = max(0.0, min(1.0, loc.x / w))
        let ny = max(0.0, min(1.0, 1.0 - (loc.y / h)))
        return (nx, ny)
    }

    override func mouseDown(with event: NSEvent) {
        let (nx, ny) = normalizedPoint(for: event)
        dragStart = CGPoint(x: nx, y: ny)
    }

    override func mouseUp(with event: NSEvent) {
        let (x2, y2) = normalizedPoint(for: event)
        guard let start = dragStart else { return }
        dragStart = nil
        let dist = hypot(x2 - start.x, y2 - start.y)
        if dist < 0.015 {
            onControl?(RemoteControlEvent(kind: "tap", x: x2, y: y2))
        } else {
            onControl?(RemoteControlEvent(kind: "swipe", x: start.x, y: start.y, x2: x2, y2: y2))
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let (nx, ny) = normalizedPoint(for: event)
        let dy = event.scrollingDeltaY > 0 ? 0.18 : -0.18
        onControl?(RemoteControlEvent(
            kind: "swipe",
            x: nx,
            y: max(0.1, min(0.9, ny)),
            x2: nx,
            y2: max(0.05, min(0.95, ny + dy))
        ))
    }
}

private struct InteractiveRTCVideoView: NSViewRepresentable {
    let videoTrack: RTCVideoTrack
    let onControl: (RemoteControlEvent) -> Void

    func makeNSView(context: Context) -> ControllableVideoContainer {
        let container = ControllableVideoContainer()
        container.onControl = onControl
        videoTrack.add(container.videoView)
        context.coordinator.currentTrack = videoTrack
        return container
    }

    func updateNSView(_ nsView: ControllableVideoContainer, context: Context) {
        nsView.onControl = onControl
        if context.coordinator.currentTrack !== videoTrack {
            context.coordinator.currentTrack?.remove(nsView.videoView)
            videoTrack.add(nsView.videoView)
            context.coordinator.currentTrack = videoTrack
        }
    }

    static func dismantleNSView(_ nsView: ControllableVideoContainer, coordinator: Coordinator) {
        coordinator.currentTrack?.remove(nsView.videoView)
        coordinator.currentTrack = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var currentTrack: RTCVideoTrack?
    }
}
