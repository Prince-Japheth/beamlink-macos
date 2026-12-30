import BeamCore
import BeamPlatform
import SwiftUI
@preconcurrency import WebRTC

public struct CameraMicView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var phoneFacing: String = "back"
    @AppStorage("beamlink.cameraMicTourSeen") private var hasSeenTour: Bool = false
    @State private var showTour: Bool = false
    @State private var showInstallWarning: Bool = false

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
                Button("Guide") {
                    showTour = true
                }
                .controlSize(.small)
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
                            if viewModel.isInstallingVirtualMic {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Button("Remove") {
                                    viewModel.uninstallVirtualMicDriver()
                                }
                                .controlSize(.small)
                            }
                        }
                    } else if viewModel.isInstallingVirtualMic {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Installing “BeamLink Phone Mic”…")
                                    .font(.subheadline.weight(.medium))
                                Text(viewModel.virtualMicInstallMessage ?? "Reloading macOS audio…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else if viewModel.isVirtualMicFilePresent {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Driver copied — waiting for macOS audio")
                                    .font(.subheadline.weight(.medium))
                                Text("Click Finish Setup to reload macOS audio and register “BeamLink Phone Mic”.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Finish Setup") {
                                showInstallWarning = true
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    } else {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Install “BeamLink Phone Mic”")
                                    .font(.subheadline.weight(.medium))
                                Text("One-click setup so Zoom, Meet, Discord & FaceTime see your phone as a real Mac mic. macOS will ask for your password once.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Enable Mac Virtual Mic") {
                                showInstallWarning = true
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }

                    if !viewModel.isInstallingVirtualMic, let msg = viewModel.virtualMicInstallMessage, !msg.isEmpty {
                        Label {
                            Text(msg)
                                .font(.caption)
                        } icon: {
                            Image(systemName: viewModel.virtualMicInstallIsError ? "xmark.circle.fill" : "info.circle.fill")
                        }
                        .foregroundStyle(viewModel.virtualMicInstallIsError ? .red : .secondary)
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
            if !hasSeenTour {
                showTour = true
            }
        }
        .sheet(isPresented: $showTour) {
            CameraMicTourSheet {
                hasSeenTour = true
                showTour = false
            }
        }
        .alert("Administrator Permission Required", isPresented: $showInstallWarning) {
            Button("Continue") {
                viewModel.installVirtualMicDriver()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Next, macOS will ask for administrator access and say “Apple could not verify this script is free of malware.”\n\nThat standard warning appears because BeamLink copies the local BeamLinkMic.driver into /Library/Audio/Plug-Ins/HAL/ and restarts macOS audio so apps like Zoom, Meet, FaceTime, and Discord can see your phone as a real microphone. Nothing else on your Mac is modified.")
        }
    }
}

private struct CameraMicTourSheet: View {
    let onDone: () -> Void
    @State private var step: Int = 0

    private let steps: [(icon: String, title: String, body: String)] = [
        (
            "mic.fill",
            "Phone Mic as a Real Mac Mic",
            "In BeamLink › Pairing & Settings › Camera & Mic, click “Enable Mac Virtual Mic”. macOS will show a standard “Apple could not verify this script” admin prompt — enter your password once so “BeamLink Phone Mic” appears in Zoom, Google Meet, FaceTime, and Discord."
        ),
        (
            "video.fill",
            "Phone Camera as a Mac Webcam",
            "Click “Copy OBS URL”, add a Browser Source in OBS Studio (http://127.0.0.1:47470/), then press Start Virtual Camera. Prefer no OBS? Use “Pop-Out Clean Window” for a borderless live feed."
        ),
        (
            "arrow.left.arrow.right",
            "Cam + Mic, Camera, or Mic Only",
            "Stream in either direction with independent modes. On Android, non-root limits block replacing the system camera inside WhatsApp or Meet, so BeamLink adds “BeamLink Mac Camera” to Android's camera picker."
        )
    ]

    var body: some View {
        let current = steps[step]
        VStack(spacing: 16) {
            HStack {
                Text("Camera & Mic Tour")
                    .font(.headline)
                Spacer()
                Text("\(step + 1) of \(steps.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 10) {
                Image(systemName: current.icon)
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 60, height: 60)
                    .background(Color.accentColor.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                Text(current.title)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)

                Text(current.body)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)

            HStack(spacing: 6) {
                ForEach(0..<steps.count, id: \.self) { idx in
                    Circle()
                        .fill(idx == step ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: 7, height: 7)
                }
            }

            HStack {
                if step > 0 {
                    Button("Back") { step -= 1 }
                } else {
                    Button("Skip") { onDone() }
                }
                Spacer()
                if step < steps.count - 1 {
                    Button("Next") { step += 1 }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Get Started") { onDone() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(20)
        .frame(width: 390)
    }
}

/// Floating helper window shown when the phone mic starts streaming,
/// guiding the user to switch macOS Input to "BeamLink Phone Mic".
public struct PhoneMicGuideWindowView: View {
    @ObservedObject var viewModel: AppViewModel
    let onClose: () -> Void
    @AppStorage("beamlink.hidePhoneMicSetupGuide") private var hideGuide: Bool = false
    private let pollTimer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    public init(viewModel: AppViewModel, onClose: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onClose = onClose
    }

    public var body: some View {
        let isActive = viewModel.isPhoneMicDefaultInput
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: isActive ? "checkmark.circle.fill" : "mic.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(isActive ? Color.green : Color.accentColor)
                    .frame(width: 44, height: 44)
                    .background((isActive ? Color.green : Color.accentColor).opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(isActive ? "Phone Mic Is Active" : "Use Phone Mic in Mac Apps")
                        .font(.headline)
                    Text(isActive ? "Messages, Zoom & Meet are now using your phone." : "Your phone mic is streaming to this Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if isActive {
                Text("“BeamLink Phone Mic” is selected as your Mac's default input device. Record your voice message in iMessage as usual.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Open Sound Settings and choose **BeamLink Phone Mic** under **Input** so Messages (iMessage), Voice Memos, Zoom, Meet, and Discord use your phone's mic.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                viewModel.openSoundInputSettings()
            } label: {
                Text("Open Sound Settings")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            HStack {
                Toggle("Don't show again", isOn: $hideGuide)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(isActive ? "Done" : "Got It") {
                    onClose()
                }
                .controlSize(.small)
            }
        }
        .padding(18)
        .frame(width: 370)
        .onAppear {
            viewModel.refreshVirtualMicStatus()
        }
        .onReceive(pollTimer) { _ in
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
