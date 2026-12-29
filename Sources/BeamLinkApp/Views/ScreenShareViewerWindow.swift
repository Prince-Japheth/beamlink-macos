import AppKit
import BeamCore
import BeamPlatform
import SwiftUI
@preconcurrency import WebRTC

public struct ScreenShareViewerWindow: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var toggleOrientationToken = 0
    public var onDismiss: (() -> Void)?

    public init(viewModel: AppViewModel, onDismiss: (() -> Void)? = nil) {
        self.viewModel = viewModel
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle()
                    .fill(viewModel.screenShareRole == .idle ? Color.gray : Color.green)
                    .frame(width: 8, height: 8)
                    .help(viewModel.screenShareStatus)
                Text(compactStatus)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(viewModel.screenShareStatus)

                Spacer(minLength: 4)

                if viewModel.screenShareRole == .viewing {
                    Button {
                        viewModel.sendRemoteControl(RemoteControlEvent(kind: "nav", key: "back"))
                    } label: {
                        IconsaxIcon("arrow-left-2", size: 15)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .beamTooltip("Android Back (or right-click)", edge: .bottom)

                    Button {
                        viewModel.sendRemoteControl(RemoteControlEvent(kind: "nav", key: "home"))
                    } label: {
                        IconsaxIcon("home-2", size: 13)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .beamTooltip("Android Home", edge: .bottom)

                    Button {
                        viewModel.sendRemoteControl(RemoteControlEvent(kind: "nav", key: "recents"))
                    } label: {
                        Text("□")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .beamTooltip("Android Recents", edge: .bottom)

                    Button {
                        toggleOrientationToken += 1
                    } label: {
                        IconsaxIcon("refresh", size: 13)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .beamTooltip("Rotate window", edge: .bottom)
                }

                Button {
                    viewModel.toggleRemoteAudioMute()
                } label: {
                    Text(viewModel.isRemoteAudioMuted ? "Unmute" : "Mute")
                        .font(.caption.weight(.medium))
                }
                .controlSize(.small)
                .beamTooltip(viewModel.isRemoteAudioMuted ? "Unmute audio" : "Mute audio", edge: .bottom)

                Button("Stop", role: .destructive) {
                    viewModel.stopScreenShare()
                    closeViewer()
                }
                .controlSize(.small)
                .help("Stop screen share session")
            }
            .padding(.horizontal, 8)
            .frame(height: 38)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            if let track = viewModel.remoteVideoTrack {
                InteractiveRTCVideoView(
                    videoTrack: track,
                    toggleOrientationToken: toggleOrientationToken
                ) { event in
                    viewModel.sendRemoteControl(event)
                }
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
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.92))
            }
        }
        .frame(minWidth: 260, minHeight: 320)
        .onChange(of: viewModel.screenShareRole) { oldRole, newRole in
            if oldRole != .idle && newRole == .idle {
                closeViewer()
            }
        }
    }

    private func closeViewer() {
        if let onDismiss {
            onDismiss()
        } else {
            dismissWindow(id: "screen-share")
        }
    }

    private var compactStatus: String {
        switch viewModel.screenShareRole {
        case .viewing: return "Live"
        case .sharing: return "Sharing"
        case .idle: return "Idle"
        }
    }
}

private final class TouchOverlayView: NSView {
    var onMouseDown: ((NSEvent) -> Void)?
    var onMouseDragged: ((NSEvent) -> Void)?
    var onMouseUp: ((NSEvent) -> Void)?
    var onRightMouseUp: ((NSEvent) -> Void)?
    var onScrollWheel: ((NSEvent) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }
    override func mouseDown(with event: NSEvent) { onMouseDown?(event) }
    override func mouseDragged(with event: NSEvent) { onMouseDragged?(event) }
    override func mouseUp(with event: NSEvent) { onMouseUp?(event) }
    override func rightMouseUp(with event: NSEvent) { onRightMouseUp?(event) }
    override func scrollWheel(with event: NSEvent) { onScrollWheel?(event) }
}

private final class ControllableVideoContainer: NSView, RTCVideoViewDelegate {
    let videoView = RTCMTLNSVideoView()
    private let touchOverlay = TouchOverlayView()
    var onControl: ((RemoteControlEvent) -> Void)?
    private var dragStart: CGPoint?
    private var dragStartTime: TimeInterval = 0
    private var currentVideoSize: CGSize = .zero
    private var lastResizedAspect: CGFloat?

    // Scroll coalescing state so macOS trackpad inertia doesn't flood Android AccessibilityService
    private var pendingScrollDeltaY: Double = 0
    private var pendingScrollPoint: (Double, Double)?
    private var lastScrollDispatchTime: TimeInterval = 0
    private var scrollFlushWorkItem: DispatchWorkItem?
    private let scrollIntervalSeconds: TimeInterval = 0.095

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        videoView.wantsLayer = true
        videoView.delegate = self
        videoView.translatesAutoresizingMaskIntoConstraints = false
        touchOverlay.translatesAutoresizingMaskIntoConstraints = false

        addSubview(videoView)
        addSubview(touchOverlay)

        NSLayoutConstraint.activate([
            videoView.leadingAnchor.constraint(equalTo: leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: trailingAnchor),
            videoView.topAnchor.constraint(equalTo: topAnchor),
            videoView.bottomAnchor.constraint(equalTo: bottomAnchor),
            touchOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            touchOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            touchOverlay.topAnchor.constraint(equalTo: topAnchor),
            touchOverlay.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        touchOverlay.onMouseDown = { [weak self] event in
            self?.handleMouseDown(event)
        }
        touchOverlay.onMouseUp = { [weak self] event in
            self?.handleMouseUp(event)
        }
        touchOverlay.onRightMouseUp = { [weak self] _ in
            self?.onControl?(RemoteControlEvent(kind: "nav", key: "back"))
        }
        touchOverlay.onScrollWheel = { [weak self] event in
            self?.handleScrollWheel(event)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func cancelPendingScroll() {
        scrollFlushWorkItem?.cancel()
        scrollFlushWorkItem = nil
        pendingScrollDeltaY = 0
        pendingScrollPoint = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBackingScale()
        if currentVideoSize.width > 10, currentVideoSize.height > 10 {
            let aspect = currentVideoSize.width / currentVideoSize.height
            lastResizedAspect = aspect
            DispatchQueue.main.async { [weak self] in
                self?.resizeWindowToFit(aspect: aspect)
            }
        }
    }

    func toggleWindowOrientation() {
        guard let window else { return }
        let toolbarH: CGFloat = 39
        let content = window.contentRect(forFrameRect: window.frame).size
        let videoW = max(260, content.width)
        let videoH = max(260, content.height - toolbarH)
        let targetAspect: CGFloat
        if currentVideoSize.width > 10, currentVideoSize.height > 10 {
            let native = currentVideoSize.width / currentVideoSize.height
            targetAspect = videoH >= videoW ? max(native, 1.0 / native) : min(native, 1.0 / native)
        } else {
            targetAspect = videoH >= videoW ? (16.0 / 9.0) : (9.0 / 16.0)
        }
        resizeWindowToFit(aspect: targetAspect)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
    }

    private func updateBackingScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        videoView.layer?.contentsScale = scale
    }

    nonisolated func videoView(_ videoView: RTCVideoRenderer, didChangeVideoSize size: CGSize) {
        guard size.width > 10, size.height > 10 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.currentVideoSize = size
            let aspect = size.width / size.height
            let shouldResize: Bool
            if let prev = self.lastResizedAspect {
                shouldResize = abs(prev - aspect) > 0.08
            } else {
                shouldResize = true
            }
            if shouldResize {
                self.lastResizedAspect = aspect
                self.resizeWindowToFit(aspect: aspect)
            }
        }
    }

    private func resizeWindowToFit(aspect: CGFloat) {
        guard let window else { return }
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame
        let screenW = visible?.width ?? 1440
        let screenH = visible?.height ?? 900
        let toolbarH: CGFloat = 39

        let targetW: CGFloat
        let targetH: CGFloat
        if aspect < 1.0 {
            let targetVideoH = min(screenH * 0.85, 760)
            targetW = max(280, round(targetVideoH * aspect))
            targetH = targetVideoH + toolbarH
        } else {
            let w = min(screenW * 0.72, 920)
            let vh = max(280, round(w / aspect))
            targetW = w
            targetH = min(screenH * 0.82, vh + toolbarH)
        }
        // Keep the window centered vertically and horizontally on the visible display
        window.setContentSize(NSSize(width: targetW, height: targetH))
        window.center()
    }

    private func videoRect(in bounds: CGRect) -> CGRect {
        guard currentVideoSize.width > 10, currentVideoSize.height > 10,
              bounds.width > 1, bounds.height > 1 else {
            return bounds
        }
        let videoAspect = currentVideoSize.width / currentVideoSize.height
        let viewAspect = bounds.width / bounds.height
        if viewAspect > videoAspect {
            let w = bounds.height * videoAspect
            let x = (bounds.width - w) * 0.5
            return CGRect(x: x, y: 0, width: w, height: bounds.height)
        } else {
            let h = bounds.width / videoAspect
            let y = (bounds.height - h) * 0.5
            return CGRect(x: 0, y: y, width: bounds.width, height: h)
        }
    }

    private func normalizedPoint(for event: NSEvent) -> (Double, Double)? {
        let loc = convert(event.locationInWindow, from: nil)
        let rect = videoRect(in: bounds)
        guard rect.width > 1, rect.height > 1, rect.contains(loc) else {
            return nil
        }
        let nx = max(0.0, min(1.0, (loc.x - rect.minX) / rect.width))
        let ny = max(0.0, min(1.0, 1.0 - ((loc.y - rect.minY) / rect.height)))
        return (nx, ny)
    }

    private func handleMouseDown(_ event: NSEvent) {
        guard let (nx, ny) = normalizedPoint(for: event) else {
            dragStart = nil
            return
        }
        dragStart = CGPoint(x: nx, y: ny)
        dragStartTime = CACurrentMediaTime()
    }

    private func handleMouseUp(_ event: NSEvent) {
        guard let start = dragStart else { return }
        dragStart = nil
        let rect = videoRect(in: bounds)
        let loc = convert(event.locationInWindow, from: nil)
        let x2 = max(0.0, min(1.0, (loc.x - rect.minX) / max(1.0, rect.width)))
        let y2 = max(0.0, min(1.0, 1.0 - ((loc.y - rect.minY) / max(1.0, rect.height))))
        let dist = hypot(x2 - start.x, y2 - start.y)
        if dist < 0.015 {
            onControl?(RemoteControlEvent(kind: "tap", x: x2, y: y2))
        } else {
            let elapsedMs = (CACurrentMediaTime() - dragStartTime) * 1000.0
            let durationMs = min(130.0, max(55.0, elapsedMs * 0.65))
            onControl?(RemoteControlEvent(kind: "swipe", x: start.x, y: start.y, x2: x2, y2: y2, dx: durationMs))
        }
    }

    private func handleScrollWheel(_ event: NSEvent) {
        if event.momentumPhase == .ended || event.momentumPhase == .cancelled {
            return
        }
        let delta = Double(event.scrollingDeltaY)
        guard abs(delta) >= 0.5 else { return }
        guard let (nx, ny) = normalizedPoint(for: event) else { return }

        pendingScrollDeltaY += delta
        pendingScrollPoint = (nx, ny)

        let now = CACurrentMediaTime()
        let elapsed = now - lastScrollDispatchTime
        if elapsed >= scrollIntervalSeconds {
            scrollFlushWorkItem?.cancel()
            scrollFlushWorkItem = nil
            flushPendingScroll()
        } else if scrollFlushWorkItem == nil {
            let delay = max(0.01, scrollIntervalSeconds - elapsed)
            let work = DispatchWorkItem { [weak self] in
                self?.scrollFlushWorkItem = nil
                self?.flushPendingScroll()
            }
            scrollFlushWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func flushPendingScroll() {
        let accum = pendingScrollDeltaY
        guard let pt = pendingScrollPoint, abs(accum) >= 0.5 else {
            pendingScrollDeltaY = 0
            return
        }
        pendingScrollDeltaY = 0
        lastScrollDispatchTime = CACurrentMediaTime()
        let dist = min(0.36, max(0.08, abs(accum) * 0.0045))
        let signedDist = accum > 0 ? dist : -dist
        let y1 = max(0.12, min(0.88, pt.1))
        let y2 = max(0.05, min(0.95, y1 + signedDist))
        onControl?(RemoteControlEvent(
            kind: "swipe",
            x: pt.0,
            y: y1,
            x2: pt.0,
            y2: y2,
            dx: 85.0
        ))
    }
}

private struct InteractiveRTCVideoView: NSViewRepresentable {
    let videoTrack: RTCVideoTrack
    let toggleOrientationToken: Int
    let onControl: (RemoteControlEvent) -> Void

    func makeNSView(context: Context) -> ControllableVideoContainer {
        let container = ControllableVideoContainer()
        container.onControl = onControl
        videoTrack.add(container.videoView)
        context.coordinator.currentTrack = videoTrack
        context.coordinator.lastOrientationToken = toggleOrientationToken
        return container
    }

    func updateNSView(_ nsView: ControllableVideoContainer, context: Context) {
        nsView.onControl = onControl
        if context.coordinator.currentTrack !== videoTrack {
            context.coordinator.currentTrack?.remove(nsView.videoView)
            videoTrack.add(nsView.videoView)
            context.coordinator.currentTrack = videoTrack
        }
        if context.coordinator.lastOrientationToken != toggleOrientationToken {
            context.coordinator.lastOrientationToken = toggleOrientationToken
            nsView.toggleWindowOrientation()
        }
    }

    static func dismantleNSView(_ nsView: ControllableVideoContainer, coordinator: Coordinator) {
        nsView.cancelPendingScroll()
        nsView.videoView.delegate = nil
        coordinator.currentTrack?.remove(nsView.videoView)
        coordinator.currentTrack = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var currentTrack: RTCVideoTrack?
        var lastOrientationToken: Int = 0
    }
}
