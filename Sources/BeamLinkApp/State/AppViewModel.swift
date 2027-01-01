import AppKit
import CoreGraphics
import Foundation
import os
import BeamCore
import BeamPlatform
import BeamRealtime
import UniformTypeIdentifiers
@preconcurrency import WebRTC

@MainActor
public final class AppViewModel: ObservableObject {
    private static let logger = Logger(subsystem: "com.beamlink.macos", category: "AppViewModel")
    @Published public var connectionState: ConnectionState = .unconfigured
    @Published public var statusDetail: String?
    @Published public var peers: [PairedDevice] = []
    @Published public var isLocalLinkStuck = false
    @Published public var isRestartingWiFi = false
    @Published public var activeTransfers: [TransferRecord] = []
    @Published public var recentTransfers: [TransferRecord] = []
    @Published public var pairingCode: String = ""
    @Published public var fingerprint: String = "--------"
    @Published public var supabaseURLText: String = ""
    @Published public var publishableKeyText: String = ""
    @Published public var preferences: SyncPreferences
    @Published public var launchAtLogin: Bool = false
    @Published public var isRinging: Bool = false
    @Published public var activeCall: CallStatePayload?
    @Published public var recentSms: [SmsReceivedPayload] = []
    @Published public var screenShareRole: ScreenShareRole = .idle
    @Published public var screenShareStatus: String = "Idle"
    @Published public var remoteVideoTrack: RTCVideoTrack?
    @Published public var isRemoteAudioMuted: Bool = false
    @Published public var shouldOpenScreenShareWindow: Bool = false
    @Published public var cameraMicRole: CameraMicRole = .idle
    @Published public var cameraMicStatus: String = "Idle"
    @Published public var remoteCameraTrack: RTCVideoTrack?
    @Published public var isCameraMicMuted: Bool = false
    @Published public var virtualMicName: String? = VirtualMicRouter.virtualMicDeviceName()
    @Published public var isVirtualMicFilePresent: Bool = VirtualMicRouter.isDriverFilePresent
    @Published public var isInstallingVirtualMic: Bool = false
    @Published public var virtualMicInstallMessage: String?
    @Published public var virtualMicInstallIsError: Bool = false
    @Published public var monitorPhoneMicOnSpeakers: Bool = false {
        didSet { cameraMic.monitorOnSpeakers = monitorPhoneMicOnSpeakers }
    }
    @Published public var shouldOpenCameraPopout: Bool = false
    @Published public var shouldOpenPhoneMicGuide: Bool = false
    @Published public var isPhoneMicDefaultInput: Bool = VirtualMicRouter.isVirtualMicDefaultInput()
    private let cameraMic = CameraMicWebRTCManager()

    public var obsFeedURL: String { cameraMic.mjpegServer.feedURLString }
    public var isOBSInstalled: Bool { FileManager.default.fileExists(atPath: "/Applications/OBS.app") }
    @Published public var lastFeedback: String?
    @Published public var remoteFilePath: String = ""
    @Published public var remoteFileEntries: [RemoteFileEntry] = []
    @Published public var remoteFileError: String?
    @Published public var isLoadingRemoteFiles: Bool = false

    public var onOpenPanelRequested: (() -> Void)?
    public var onShowPermissionGuide: ((PermissionGuideKind) -> Void)?
    public let voiceTalk = VoiceTalkManager()
    @Published public var isVoiceRecording: Bool = false
    @Published public var isVoicePlaying: Bool = false
    @Published public var voiceElapsedSeconds: Int = 0
    private var voiceTimer: Timer?
    private let keychain = KeychainStore()
    private let notifications = NotificationManager()
    private let screenShare = WebRTCScreenShareManager()
    private let clipboardGuard = ClipboardSyncGuard()
    private lazy var clipboardWriter = ClipboardWriter(guardState: clipboardGuard)
    private lazy var clipboardMonitor = ClipboardMonitor(
        guardState: clipboardGuard,
        preferencesProvider: { [weak self] in self?.preferences ?? SyncPreferences() },
        onCapture: { [weak self] snapshot in
            Task { @MainActor [weak self] in
                await self?.sendSnapshot(snapshot, forceNotify: false)
            }
        }
    )

    private let deviceId: String
    private let deviceName: String
    private let engine: SyncEngine
    private var masterSecret: Data?
    private var supabaseConfig: SupabaseConfig?
    private var eventTask: Task<Void, Never>?
    private var lastOfflineAlertAt: Date?
    private var lastRemoteCommandCheckAt: Date?
    private var lastNotifiedProgress: [String: (time: Date, pct: Int)] = [:]

    private static let maxHistoryCount = 15

    public init() {
        self.deviceId = keychain.loadOrCreateDeviceId()
        self.deviceName = Host.current().localizedName ?? "Mac"
        self.engine = SyncEngine(deviceId: deviceId, deviceName: deviceName)
        self.preferences = keychain.loadPreferences()
        if !UserDefaults.standard.bool(forKey: "migrated_defaults_v2") {
            UserDefaults.standard.set(true, forKey: "migrated_defaults_v2")
            if self.preferences.liquidGlassStyle == .clear {
                self.preferences.liquidGlassStyle = .regular
                self.preferences.liquidGlassEnabled = true
            }
            // Exclude pictures from automatic clipboard sync by default.
            self.preferences.syncImages = false
            keychain.savePreferences(self.preferences)
        }
        self.launchAtLogin = LaunchAtLoginManager.isEnabled

        // Load Supabase config (Keychain -> local gitignored JSON)
        if let saved = keychain.loadSupabaseConfig(), saved.isConfigured {
            self.supabaseConfig = saved
        } else if let local = SupabaseConfig.loadLocalDefault() {
            self.supabaseConfig = local
            keychain.saveSupabaseConfig(local)
        }
        self.supabaseURLText = supabaseConfig?.supabaseUrl ?? ""
        self.publishableKeyText = supabaseConfig?.publishableKey ?? ""

        // Check CLI flag or optional local pairing override (for automated setup)
        if let overrideCode = Self.readOverridePairingCode(),
           let decoded = try? PairingCode.decode(overrideCode) {
            self.masterSecret = decoded
            keychain.saveMasterSecret(decoded)
        } else if let savedSecret = keychain.loadMasterSecret(), savedSecret.count == 32 {
            self.masterSecret = savedSecret
        } else {
            let fresh = KeyDerivation.generateMasterSecret()
            self.masterSecret = fresh
            keychain.saveMasterSecret(fresh)
        }

        refreshPairingDisplay()
        notifications.onStopRingRequested = { [weak self] in
            Task { @MainActor [weak self] in
                self?.isRinging = false
                self?.lastFeedback = "Ringing stopped."
            }
        }
        notifications.onOpenPanelRequested = { [weak self] in
            Task { @MainActor [weak self] in
                self?.onOpenPanelRequested?()
            }
        }
        notifications.onOpenMirroredNotification = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.sendRemoteCommand(RemoteControlEvent(kind: "nav", key: "notifications"))
                self.requestAndroidScreenShare()
            }
        }
        notifications.onCallActionRequested = { [weak self] action in
            Task { @MainActor [weak self] in
                self?.sendCallAction(action)
            }
        }
        notifications.onSmsReplyRequested = { [weak self] sender, body in
            Task { @MainActor [weak self] in
                self?.sendSms(to: sender, body: body)
            }
        }
        notifications.onCopyCodeRequested = { [weak self] code in
            Task { @MainActor [weak self] in
                self?.clipboardWriter.writeText(code)
                self?.lastFeedback = "Code copied."
            }
        }
        notifications.onRestartWiFiRequested = { [weak self] in
            Task { @MainActor [weak self] in self?.restartWiFi() }
        }
        notifications.requestAuthorizationIfPossible()
        wireScreenShareCallbacks()
        clipboardMonitor.start()
        observeEngine()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.reconnectEngine()
            }
        }
        Task { await reconnectEngine() }
    }

    public var menuBarImage: NSImage {
        MenuBarIconRenderer.render(state: connectionState, hasPeers: !peers.isEmpty)
    }

    public func toggleAutoSync(_ enabled: Bool) {
        preferences.autoSyncEnabled = enabled
        savePreferences()
    }

    public func savePreferences() {
        keychain.savePreferences(preferences)
        Task { await engine.updatePreferences(preferences) }
    }

    public func chooseDownloadsFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Folder"
        panel.message = "Select where BeamLink should save received files."
        panel.directoryURL = URL(fileURLWithPath: preferences.downloadsFolderPath, isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url {
            preferences.downloadsFolderPath = url.path
            savePreferences()
            lastFeedback = "Downloads folder set to \(url.lastPathComponent)."
        }
    }

    public func resetDownloadsFolder() {
        preferences.downloadsFolderPath = SyncPreferences.defaultDownloadsPath
        savePreferences()
        lastFeedback = "Downloads folder reset to default."
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLoginManager.setEnabled(enabled)
            launchAtLogin = enabled
        } catch {
            lastFeedback = "Launch at Login failed: \(error.localizedDescription)"
        }
    }

    public func saveSupabaseConfig() {
        let cfg = SupabaseConfig(supabaseUrl: supabaseURLText, publishableKey: publishableKeyText)
        guard cfg.realtimeWebSocketURL != nil else {
            lastFeedback = "Use a valid https:// Supabase project URL and publishable key."
            return
        }
        supabaseConfig = cfg
        keychain.saveSupabaseConfig(cfg)
        lastFeedback = "Supabase config saved."
        Task { await reconnectEngine() }
    }

    public func applyPairingCode(_ code: String) -> Bool {
        do {
            let secret = try PairingCode.decode(code)
            masterSecret = secret
            keychain.saveMasterSecret(secret)
            peers.removeAll()
            refreshPairingDisplay()
            lastFeedback = "Paired with new secret (\(fingerprint))."
            Task { await reconnectEngine() }
            return true
        } catch {
            lastFeedback = error.localizedDescription
            return false
        }
    }

    public func rotatePairingKey() {
        let fresh = KeyDerivation.generateMasterSecret()
        masterSecret = fresh
        keychain.saveMasterSecret(fresh)
        peers.removeAll()
        refreshPairingDisplay()
        lastFeedback = "Generated new secret (\(fingerprint)). Re-pair Android."
        Task { await reconnectEngine() }
    }

    public func unpair() {
        keychain.deleteMasterSecret()
        masterSecret = nil
        peers.removeAll()
        pairingCode = ""
        fingerprint = "--------"
        Task { await engine.stop() }
        connectionState = .unpaired
    }

    public func copyPairingCode() {
        guard !pairingCode.isEmpty else { return }
        clipboardWriter.writeText(pairingCode)
        lastFeedback = "Pairing code copied."
    }

    // MARK: - Phone availability

    private static let checkingPhoneMessage = "Checking that your phone is online..."

    /// Runs `action` only if the phone actually answers; otherwise says why not.
    private func withPhone(
        onOffline: (@MainActor (String) -> Void)? = nil,
        _ action: @escaping @MainActor () async -> Void
    ) {
        Task {
            guard await ensurePhoneReachable() else {
                onOffline?(phoneOfflineMessage)
                return
            }
            await action()
        }
    }

    private func ensurePhoneReachable() async -> Bool {
        if await engine.heardFromPeer(within: 5) { return true }
        lastFeedback = Self.checkingPhoneMessage
        guard await engine.checkPeerReachable() else {
            reportPhoneOffline()
            return false
        }
        if lastFeedback == Self.checkingPhoneMessage { lastFeedback = nil }
        return true
    }

    public static let stuckLinkMessage = "Your phone is on this network, but its replies aren't getting through. Restarting this Mac's Wi-Fi usually fixes it."

    public func restartWiFi() {
        guard !isRestartingWiFi else { return }
        isRestartingWiFi = true
        lastFeedback = "Restarting Wi-Fi..."
        notifications.clearStuckLinkNotification()
        Task {
            do {
                try await WiFiRestarter.restart()
                lastFeedback = "Wi-Fi restarted. Reconnecting to your phone..."
            } catch {
                lastFeedback = "Couldn't restart Wi-Fi: \(error.localizedDescription) Turn it off and on from the menu bar."
            }
            isRestartingWiFi = false
        }
    }

    private var phoneOfflineMessage: String {
        if isLocalLinkStuck { return Self.stuckLinkMessage }
        switch connectionState {
        case .unconfigured, .unpaired:
            return "No phone is paired. Open Pairing & Settings to pair one."
        case .connected, .local:
            return "Your phone is offline. Open BeamLink on it, then connect it to the internet or to the same Wi-Fi as this Mac."
        default:
            return "This Mac isn't connected. Check its internet, or join the same Wi-Fi as your phone."
        }
    }

    private func reportPhoneOffline() {
        let message = phoneOfflineMessage
        lastFeedback = message
        // The panel may be closed (Finder, notifications, shortcuts), so also alert.
        // Limited so a burst of remote-control taps doesn't stack notifications.
        if let last = lastOfflineAlertAt, Date().timeIntervalSince(last) < 5 { return }
        lastOfflineAlertAt = Date()
        notifications.notify(title: "Phone Not Connected", body: message)
    }

    /// Refreshes the device list, e.g. when the panel opens.
    public func refreshPhoneStatus() {
        Task { _ = await engine.checkPeerReachable() }
    }

    public func sendPing() {
        withPhone { [self] in
            await engine.sendPing(message: "Ping from \(deviceName)")
            lastFeedback = "Ping sent."
        }
    }

    public func sendCallAction(_ action: String, number: String? = nil) {
        if action == "reject" || action == "hangup" {
            activeCall = nil
            notifications.clearIncomingCallNotification()
        } else if action == "answer" {
            notifications.clearIncomingCallNotification()
        }
        withPhone { [self] in
            await engine.sendCallAction(action, number: number)
            switch action {
            case "dial": lastFeedback = "Calling \(number ?? "") on Android..."
            case "answer": lastFeedback = "Answering call on Android..."
            case "reject": lastFeedback = "Declined call."
            case "hangup": lastFeedback = "Ended call."
            default: break
            }
        }
    }

    public func sendSms(to: String, body: String) {
        let trimmedTo = to.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTo.isEmpty, !trimmedBody.isEmpty else { return }
        withPhone { [self] in
            lastFeedback = "Sending SMS to \(trimmedTo)..."
            await engine.sendSms(to: trimmedTo, body: trimmedBody)
        }
    }

    public func sendClipboardNow() {
        withPhone { [self] in
            guard let snapshot = clipboardMonitor.captureCurrentSnapshot(respectAutoSyncFlags: false) else {
                lastFeedback = "Clipboard is empty or contains protected content."
                return
            }
            await sendSnapshot(snapshot, forceNotify: true)
        }
    }

    public func requestPhoneClipboard() {
        withPhone { [self] in
            await engine.sendClipboardRequest()
            lastFeedback = "Requested latest clipboard from Android..."
        }
    }

    public func pickAndSendFile() {
        withPhone { [self] in presentFilePicker() }
    }

    private func presentFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.item]
        guard panel.runModal() == .OK else { return }
        sendFiles(panel.urls)
    }

    public func sendFiles(_ urls: [URL]) {
        let files = urls.filter { url in
            guard url.isFileURL else { return false }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return !isDir
        }
        guard !files.isEmpty else {
            lastFeedback = "No sendable files selected."
            return
        }
        withPhone { [self] in
            let lan = await engine.isLanAvailable
            let cloud = await engine.isCloudAvailable
            confirmAndSend(files, lanAvailable: lan, cloudAvailable: cloud)
        }
    }

    private func confirmAndSend(_ files: [URL], lanAvailable: Bool, cloudAvailable: Bool) {
        let totalBytes = files.reduce(Int64(0)) { sum, url in
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            return sum + size
        }
        let hasLargeFile = files.contains { url in
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            return size >= ProtocolConstants.localOnlyThresholdBytes
        }

        if hasLargeFile && !lanAvailable {
            let message = "Files 20 MB or larger need both devices on the same Wi-Fi or hotspot, and your phone isn't on this one."
            lastFeedback = message
            notifications.notify(title: "Can't Send File", body: message)
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSApp.applicationIconImage
        alert.messageText = files.count == 1
            ? "Send \"\(files[0].lastPathComponent)\""
            : "Send \(files.count) files (\(formatBytes(totalBytes)))"
        alert.informativeText = hasLargeFile
            ? "Files 20 MB or larger must be sent Offline over local Wi-Fi/hotspot."
            : !lanAvailable ? "Your phone isn't on the same Wi-Fi, so this will be sent online."
            : !cloudAvailable ? "The online relay isn't connected, so this will be sent over local Wi-Fi."
            : "Choose how you want to send this to your Android phone."

        let offlineBtn = alert.addButton(withTitle: "Offline (Local LAN)")
        let onlineBtn = alert.addButton(withTitle: "Online (Relay)")
        alert.addButton(withTitle: "Cancel")
        onlineBtn.isEnabled = cloudAvailable && !hasLargeFile
        offlineBtn.isEnabled = lanAvailable
        offlineBtn.keyEquivalent = lanAvailable ? "\r" : ""
        if !lanAvailable { onlineBtn.keyEquivalent = "\r" }

        let response = alert.runModal()
        let route: TransferRoute
        switch response {
        case .alertFirstButtonReturn:
            route = .localOnly
        case .alertSecondButtonReturn:
            route = .cloudOnly
        default:
            lastFeedback = "Send cancelled."
            return
        }

        Task {
            // Answering over Wi-Fi doesn't mean the phone has internet for the relay.
            if route == .cloudOnly && lanAvailable, await !engine.probePeer(route: .cloudOnly) {
                let message = "Your phone isn't reachable online. Send it Offline (Local LAN) instead."
                lastFeedback = message
                notifications.notify(title: "Can't Send Online", body: message)
                return
            }
            startSending(files, route: route)
        }
    }

    private func startSending(_ files: [URL], route: TransferRoute) {
        let modeLabel = route == .localOnly ? "offline" : "online"
        lastFeedback = files.count == 1
            ? "Sending \(files[0].lastPathComponent) (\(modeLabel))..."
            : "Sending \(files.count) files (\(modeLabel))..."
        for (index, url) in files.enumerated() {
            Task {
                let mime = MimeTypeHelper.mimeType(for: url)
                let kind: TransferKind = mime.hasPrefix("image/") || mime.hasPrefix("video/") ? .shareMedia : .shareFile
                do {
                    try await engine.sendFile(
                        fileURL: url,
                        kind: kind,
                        mimeType: mime,
                        putInClipboard: index == 0,
                        route: route
                    )
                } catch {
                    lastFeedback = "Send failed: \(error.localizedDescription)"
                }
            }
        }
    }

    public func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        withPhone { [self] in
            await engine.sendClipboardText(text, forceNotify: true)
            lastFeedback = "Sent text to Android."
        }
    }

    public func makeServicesProvider() -> FinderServicesProvider {
        FinderServicesProvider(
            onSendFiles: { [weak self] urls in
                Task { @MainActor [weak self] in
                    self?.sendFiles(urls)
                }
            },
            onSendText: { [weak self] text in
                Task { @MainActor [weak self] in
                    self?.sendText(text)
                }
            }
        )
    }

    public func cancelTransfer(_ record: TransferRecord) {
        Task { await engine.cancelTransfer(id: record.id, direction: record.direction) }
    }

    public func clearRecentTransfers() {
        recentTransfers.removeAll()
        lastFeedback = "Cleared recent history."
    }

    public func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    public func recopyTransfer(_ record: TransferRecord) {
        if let text = record.textPreview {
            clipboardWriter.writeText(text)
            lastFeedback = "Copied text to clipboard."
        } else if let path = record.localFilePath {
            let url = URL(fileURLWithPath: path)
            if record.mimeType.hasPrefix("image/") {
                clipboardWriter.writeImage(fileURL: url)
            } else {
                clipboardWriter.writeFileURL(url)
            }
            lastFeedback = "Copied \(record.fileName) to clipboard."
        }
    }

    public func reconnect() {
        Task { await reconnectEngine() }
    }

    private func reconnectEngine() async {
        await engine.updatePreferences(preferences)
        guard let config = supabaseConfig, config.isConfigured else {
            connectionState = .unconfigured
            return
        }
        guard let secret = masterSecret else {
            connectionState = .unpaired
            return
        }
        await engine.start(config: config, masterSecret: secret)
    }

    private func sendSnapshot(_ snapshot: ClipboardSnapshot, forceNotify: Bool) async {
        switch snapshot {
        case .text(let text, _):
            await engine.sendClipboardText(text, forceNotify: forceNotify)
            if forceNotify {
                lastFeedback = "Sent clipboard text."
            }
        case .imageFile(let url, let mime, let name, _):
            // Background sync: skip quietly instead of starting a doomed transfer.
            if !forceNotify, await !engine.checkPeerReachable() {
                try? FileManager.default.removeItem(at: url)
                return
            }
            do {
                try await engine.sendFile(
                    fileURL: url,
                    kind: .clipboardImage,
                    fileName: name,
                    mimeType: mime,
                    putInClipboard: true,
                    deleteWhenFinished: true
                )
            } catch {
                try? FileManager.default.removeItem(at: url)
                lastFeedback = "Image send failed: \(error.localizedDescription)"
            }
        case .fileURL(let url, let mime, let name, _, _):
            if !forceNotify, await !engine.checkPeerReachable() { return }
            do {
                try await engine.sendFile(
                    fileURL: url,
                    kind: .clipboardFile,
                    fileName: name,
                    mimeType: mime,
                    putInClipboard: true
                )
            } catch {
                lastFeedback = "File send failed: \(error.localizedDescription)"
            }
        }
    }

    private func observeEngine() {
        eventTask?.cancel()
        eventTask = Task { [weak self] in
            guard let self else { return }
            for await event in self.engine.events {
                await MainActor.run {
                    self.handle(event)
                }
            }
        }
    }

    public func stopRinging() {
        notifications.stopRinging()
        isRinging = false
        lastFeedback = "Ringing stopped."
    }

    public func startVoiceTalk() {
        guard !isVoiceRecording else { return }
        guard !peers.isEmpty else {
            withPhone { [self] in lastFeedback = "Phone connected. Hold to talk." }
            return
        }
        voiceTalk.onAutoStop = { [weak self] url in
            Task { @MainActor [weak self] in
                self?.finishVoiceTalk(url: url)
            }
        }
        guard voiceTalk.startRecording() else {
            lastFeedback = "Microphone unavailable — check macOS Microphone permission."
            return
        }
        isVoiceRecording = true
        voiceElapsedSeconds = 0
        voiceTimer?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isVoiceRecording else { return }
                self.voiceElapsedSeconds = Int(self.voiceTalk.recordingElapsed)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        voiceTimer = timer
        lastFeedback = "Recording voice… release to send"
        // Record straight away, but stop as soon as we learn nobody will receive it.
        Task {
            guard await !engine.checkPeerReachable(), isVoiceRecording else { return }
            if let url = voiceTalk.stopRecording() { try? FileManager.default.removeItem(at: url) }
            voiceTimer?.invalidate()
            voiceTimer = nil
            isVoiceRecording = false
            voiceElapsedSeconds = 0
            reportPhoneOffline()
        }
    }

    public func stopAndSendVoiceTalk() {
        guard isVoiceRecording else { return }
        let url = voiceTalk.stopRecording()
        finishVoiceTalk(url: url)
    }

    private func finishVoiceTalk(url: URL?) {
        voiceTimer?.invalidate()
        voiceTimer = nil
        isVoiceRecording = false
        voiceElapsedSeconds = 0
        guard let url else {
            lastFeedback = "Hold longer to send a voice message."
            return
        }
        withPhone(onOffline: { _ in try? FileManager.default.removeItem(at: url) }) { [self] in
            lastFeedback = "Sending voice message…"
            do {
                try await self.engine.sendFile(
                    fileURL: url,
                    kind: .voiceNote,
                    fileName: "voice.m4a",
                    mimeType: "audio/mp4",
                    putInClipboard: false,
                    deleteWhenFinished: true
                )
            } catch {
                try? FileManager.default.removeItem(at: url)
                self.lastFeedback = "Voice send failed: \(error.localizedDescription)"
            }
        }
    }

    public func stopVoicePlayback() {
        voiceTalk.stopPlayback()
        isVoicePlaying = false
    }

    public func browseRemoteFiles(path: String) {
        isLoadingRemoteFiles = true
        remoteFileError = nil
        remoteFilePath = path
        withPhone(onOffline: { [self] message in
            isLoadingRemoteFiles = false
            remoteFileError = message
        }) { [self] in
            await engine.sendFileListRequest(path: path)
        }
    }

    public func navigateRemoteFilesUp() {
        guard !remoteFilePath.isEmpty else { return }
        let normalized = remoteFilePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = normalized.split(separator: "/").map(String.init)
        // Android shared roots live at /storage/emulated/0/<Folder>. Never walk into 0, emulated, or storage.
        if parts.count >= 4 && parts[0] == "storage" && parts[1] == "emulated" {
            if parts.count == 4 {
                browseRemoteFiles(path: "")
            } else {
                let parent = (remoteFilePath as NSString).deletingLastPathComponent
                browseRemoteFiles(path: parent)
            }
            return
        }
        let parent = (remoteFilePath as NSString).deletingLastPathComponent
        browseRemoteFiles(path: parent == "/" || parent == "." ? "" : parent)
    }

    public func downloadRemoteFile(_ entry: RemoteFileEntry) {
        withPhone(onOffline: { [self] in remoteFileError = $0 }) { [self] in
            lastFeedback = "Requesting \(entry.name)..."
            await engine.sendFileDownloadRequest(path: entry.path)
        }
    }

    private static let allowedLocalRoots: [URL] = {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL
        return [
            home.appendingPathComponent("Downloads"),
            home.appendingPathComponent("Desktop"),
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Pictures"),
            home.appendingPathComponent("Movies"),
            home
        ].map { $0.standardizedFileURL }
    }()

    nonisolated private static func isAllowedLocalPath(_ url: URL) -> Bool {
        let target = url.resolvingSymlinksInPath().standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL.path
        return target == home || target.hasPrefix(home + "/")
    }

    /// Prompts macOS upfront for access to standard folders used by Remote File Browser
    /// so the user doesn't hit per-folder prompts while away from their Mac.
    public func requestAllFolderPermissions() {
        lastFeedback = "Granting access to Mac folders..."
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = ["Downloads", "Desktop", "Documents", "Pictures", "Movies"]
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            var denied: [String] = []
            for name in folders {
                let url = home.appendingPathComponent(name)
                guard fm.fileExists(atPath: url.path) else { continue }
                do {
                    _ = try fm.contentsOfDirectory(atPath: url.path)
                } catch {
                    denied.append(name)
                }
            }
            DispatchQueue.main.async {
                if denied.isEmpty {
                    self?.lastFeedback = "All Mac folder permissions granted."
                } else {
                    self?.lastFeedback = "Allow in Privacy Settings: \(denied.joined(separator: ", "))"
                }
            }
        }
    }

    public func openFilesPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
            showPermissionGuide(.filesAndFolders)
        }
    }

    private func showPermissionGuide(_ kind: PermissionGuideKind) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.onShowPermissionGuide?(kind)
        }
    }

    nonisolated private static func buildLocalFileListResponse(request: FileListRequestPayload) -> FileListResponsePayload {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL
        if request.path.isEmpty {
            let roots = ["Downloads", "Desktop", "Documents", "Pictures", "Movies"].compactMap { name -> RemoteFileEntry? in
                let url = home.appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return nil }
                return RemoteFileEntry(name: name, path: url.path, isDir: true, sizeBytes: 0)
            }
            return FileListResponsePayload(requestId: request.requestId, path: "", entries: roots)
        }

        let dirURL = URL(fileURLWithPath: request.path).standardizedFileURL
        guard Self.isAllowedLocalPath(dirURL) else {
            return FileListResponsePayload(requestId: request.requestId, path: request.path, entries: [], error: "Access denied outside Home folder.")
        }
        do {
            let urls = try fm.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )
            let entries = urls.compactMap { url -> RemoteFileEntry? in
                guard let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]) else { return nil }
                return RemoteFileEntry(
                    name: url.lastPathComponent,
                    path: url.path,
                    isDir: vals.isDirectory ?? false,
                    sizeBytes: Int64(vals.fileSize ?? 0)
                )
            }
            .sorted { a, b in
                if a.isDir != b.isDir { return a.isDir && !b.isDir }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
            .prefix(200)
            return FileListResponsePayload(requestId: request.requestId, path: dirURL.path, entries: Array(entries))
        } catch let error as NSError {
            let folderName = dirURL.lastPathComponent.isEmpty ? "folder" : dirURL.lastPathComponent
            let isPermError = error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError
                || error.domain == NSPOSIXErrorDomain && (error.code == Int(EPERM) || error.code == Int(EACCES))
            let errText = isPermError ? "__PERMISSION_DENIED__:\(folderName)" : error.localizedDescription
            return FileListResponsePayload(requestId: request.requestId, path: request.path, entries: [], error: errText)
        }
    }

    private func currentIceConfig() -> IceServerConfig {
        IceServerConfig(
            turnUrl: preferences.turnUrl,
            turnUsername: preferences.turnUsername,
            turnPassword: preferences.turnPassword
        )
    }

    private func wireScreenShareCallbacks() {
        screenShare.onOfferCreated = { [weak self] offer in
            Task { [weak self] in await self?.engine.sendRtcOffer(offer) }
        }
        screenShare.onAnswerCreated = { [weak self] answer in
            Task { [weak self] in await self?.engine.sendRtcAnswer(answer) }
        }
        screenShare.onIceCandidate = { [weak self] ice in
            Task { [weak self] in await self?.engine.sendRtcIce(ice) }
        }
        screenShare.onRemoteVideoTrack = { [weak self] track in
            let box = UncheckedTrackBox(track: track)
            Task { @MainActor [weak self] in
                self?.remoteVideoTrack = box.track
                if box.track != nil {
                    self?.shouldOpenScreenShareWindow = true
                }
            }
        }
        screenShare.onStateChanged = { [weak self] role, status in
            Task { @MainActor [weak self] in
                self?.screenShareRole = role
                self?.screenShareStatus = status
            }
        }
        screenShare.onControlEvent = { [weak self] event in
            if event.kind == "portrait_display" {
                let w = Int(event.dx.rounded())
                let h = Int(event.dy.rounded())
                Task { [weak self] in
                    await self?.screenShare.setPortraitMode(width: w > 0 ? w : 720, height: h > 0 ? h : 1600)
                }
                return
            }
            if event.kind == "landscape_display" {
                Task { [weak self] in
                    await self?.screenShare.clearPortraitMode()
                }
                return
            }
            MacInputInjector.handle(event)
            if event.kind == "tap" {
                DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    guard MacInputInjector.isFocusedElementTextInput() else { return }
                    Self.logger.info("Focused Mac element is text input; requesting Android keyboard.")
                    self?.screenShare.sendControlEvent(RemoteControlEvent(kind: "ime", text: "show"))
                }
            }
        }
        screenShare.onSessionStopped = { [weak self] reason in
            Task { @MainActor [weak self] in
                self?.screenShareRole = .idle
                self?.remoteVideoTrack = nil
                self?.screenShareStatus = reason ?? "Stopped"
                self?.lastFeedback = reason ?? "Screen share stopped."
            }
        }
        cameraMic.onOfferCreated = { [weak self] offer in
            Task { await self?.engine.sendMediaOffer(offer) }
        }
        cameraMic.onAnswerCreated = { [weak self] answer in
            Task { await self?.engine.sendMediaAnswer(answer) }
        }
        cameraMic.onIceCandidate = { [weak self] ice in
            Task { await self?.engine.sendMediaIce(ice) }
        }
        cameraMic.onRemoteVideoTrack = { [weak self] track in
            let box = UncheckedTrackBox(track: track)
            Task { @MainActor [weak self] in
                self?.remoteCameraTrack = box.track
                if box.track != nil {
                    self?.shouldOpenCameraPopout = true
                }
            }
        }
        cameraMic.onStateChanged = { [weak self] role, status in
            Task { @MainActor [weak self] in
                self?.cameraMicRole = role
                self?.cameraMicStatus = status
            }
        }
        cameraMic.onSessionStopped = { [weak self] reason in
            Task { @MainActor [weak self] in
                self?.cameraMicRole = .idle
                self?.remoteCameraTrack = nil
                self?.isCameraMicMuted = false
                self?.cameraMicStatus = reason ?? "Idle"
                self?.lastFeedback = reason ?? "Camera/Mic stopped."
            }
        }
    }

    public func requestPhoneCameraMic(mode: String = "both", facing: String = "back") {
        withPhone(onOffline: { [self] in cameraMicStatus = $0 }) { [self] in
            cameraMicStatus = "Requesting phone \(mode)..."
            await engine.sendMediaStreamRequest(mode: mode, facing: facing)
        }
    }

    public func startMacCameraMic(mode: String = "both") {
        withPhone(onOffline: { [self] in cameraMicStatus = $0 }) { [self] in
            await cameraMic.startStreaming(mode: mode, iceConfig: currentIceConfig())
        }
    }

    public func toggleCameraMicMute() {
        cameraMic.toggleMute()
        isCameraMicMuted = cameraMic.isMuted
    }

    public func stopCameraMic() {
        Task {
            if let stopPayload = await cameraMic.stop() {
                await engine.sendMediaStreamStop(stopPayload)
            }
            cameraMicRole = .idle
            remoteCameraTrack = nil
            isCameraMicMuted = false
            cameraMicStatus = "Idle"
        }
    }

    public func refreshVirtualMicStatus() {
        isVirtualMicFilePresent = VirtualMicRouter.isDriverFilePresent
        virtualMicName = VirtualMicRouter.virtualMicDeviceName()
        isPhoneMicDefaultInput = VirtualMicRouter.isVirtualMicDefaultInput()
    }

    public func openSoundInputSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.Sound-Settings.extension?input",
            "x-apple.systempreferences:com.apple.preference.sound?input"
        ]
        for raw in urls {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    public func installVirtualMicDriver() {
        guard !isInstallingVirtualMic else { return }
        isInstallingVirtualMic = true
        virtualMicInstallIsError = false
        virtualMicInstallMessage = "Waiting for administrator permission & reloading macOS audio…"
        lastFeedback = "Installing BeamLink Phone Mic..."
        Task {
            let result = await VirtualMicRouter.installDriverFromBundle()
            isInstallingVirtualMic = false
            refreshVirtualMicStatus()
            switch result {
            case .success(let msg):
                virtualMicInstallIsError = false
                virtualMicInstallMessage = msg
                lastFeedback = msg
            case .failure(let err):
                virtualMicInstallIsError = true
                virtualMicInstallMessage = err.localizedDescription
                lastFeedback = err.localizedDescription
            }
        }
    }

    public func uninstallVirtualMicDriver() {
        guard !isInstallingVirtualMic else { return }
        isInstallingVirtualMic = true
        virtualMicInstallIsError = false
        virtualMicInstallMessage = "Removing BeamLink Phone Mic & reloading macOS audio…"
        Task {
            let result = await VirtualMicRouter.uninstallDriver()
            isInstallingVirtualMic = false
            refreshVirtualMicStatus()
            switch result {
            case .success(let msg):
                virtualMicInstallIsError = false
                virtualMicInstallMessage = msg
                lastFeedback = msg
            case .failure(let err):
                virtualMicInstallIsError = true
                virtualMicInstallMessage = err.localizedDescription
                lastFeedback = err.localizedDescription
            }
        }
    }

    public func copyObsFeedURL() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(obsFeedURL, forType: .string)
        lastFeedback = "Copied OBS Browser Source URL: \(obsFeedURL)"
    }

    public func openOrDownloadOBS() {
        if isOBSInstalled {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/OBS.app"))
        } else if let url = URL(string: "https://obsproject.com/download") {
            NSWorkspace.shared.open(url)
        }
    }

    public func startScreenShare(withAudio: Bool = true) {
        withPhone { [self] in beginScreenShare(withAudio: withAudio) }
    }

    private func beginScreenShare(withAudio: Bool) {
        guard CGPreflightScreenCaptureAccess() else {
            Self.logger.warning("Screen Recording permission not granted for com.beamlink.macos; prompting and opening System Settings.")
            _ = CGRequestScreenCaptureAccess()
            if let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(settingsURL)
                showPermissionGuide(.screenRecording)
            }
            notifications.notify(
                title: "Screen Recording Needed",
                body: "Enable BeamLink in System Settings → Screen & System Audio Recording, then retry.",
                sound: true
            )
            let msg = "Enable Screen Recording for BeamLink on your Mac (System Settings opened), then tap View Mac Screen again."
            lastFeedback = msg
            Task {
                await engine.sendScreenShareStop(ScreenShareStopPayload(sessionId: "init-failed", reason: msg))
            }
            return
        }
        let hasControlPermission = MacInputInjector.ensureAccessibilityPermission(prompt: false)
        if !hasControlPermission {
            Self.logger.warning("Accessibility permission not granted for com.beamlink.macos; prompting and opening System Settings.")
            _ = MacInputInjector.ensureAccessibilityPermission(prompt: true)
            if let axURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(axURL)
                showPermissionGuide(.accessibility)
            }
            notifications.notify(
                title: "Accessibility Needed for Remote Control",
                body: "Enable BeamLink in System Settings → Privacy & Security → Accessibility to control your Mac from Android.",
                sound: true
            )
            lastFeedback = "Screen share starting (enable BeamLink in Accessibility for remote control)."
        }
        let ice = currentIceConfig()
        Task {
            do {
                try await screenShare.startSharing(iceConfig: ice, captureAudio: withAudio)
                lastFeedback = "Starting screen share..."
            } catch {
                Self.logger.error("ScreenShare start failed: \(error.localizedDescription, privacy: .public)")
                let msg = "Mac Screen Recording failed: \(error.localizedDescription)"
                lastFeedback = msg
                await engine.sendScreenShareStop(ScreenShareStopPayload(sessionId: "init-failed", reason: msg))
            }
        }
    }

    public func requestAndroidScreenShare() {
        withPhone { [self] in
            await engine.sendScreenShareRequest(ScreenShareRequestPayload(withAudio: true))
            lastFeedback = "Requested Android screen share..."
        }
    }

    public func sendRemoteControl(_ event: RemoteControlEvent) {
        screenShare.sendControlEvent(event)
    }

    /// Sends a mouse/keyboard/media/nav command to Android over encrypted LAN/relay (no screen share required).
    public func sendRemoteCommand(_ event: RemoteControlEvent) {
        guard !peers.isEmpty else {
            reportPhoneOffline()
            return
        }
        Task { await engine.sendRemoteControl(event) }
        // Pointer moves are too frequent to wait on, so check alongside them.
        if let last = lastRemoteCommandCheckAt, Date().timeIntervalSince(last) < 5 { return }
        lastRemoteCommandCheckAt = Date()
        Task {
            if await !engine.checkPeerReachable() { reportPhoneOffline() }
        }
    }

    public func stopScreenShare() {
        Task {
            if let stopPayload = await screenShare.stop() {
                await engine.sendScreenShareStop(stopPayload)
            }
            screenShareRole = .idle
            remoteVideoTrack = nil
            screenShareStatus = "Stopped"
            lastFeedback = "Screen share stopped."
        }
    }

    public func toggleRemoteAudioMute() {
        isRemoteAudioMuted.toggle()
        screenShare.isRemoteAudioMuted = isRemoteAudioMuted
    }

    private func handle(_ event: SyncEvent) {
        switch event {
        case .connectionState(let state, let detail):
            connectionState = state
            statusDetail = detail
        case .peerUpdated(let peer):
            if let idx = peers.firstIndex(where: { $0.id == peer.id }) {
                peers[idx] = peer
            } else {
                peers.append(peer)
            }
        case .localLinkStuck(let stuck):
            isLocalLinkStuck = stuck
            if stuck {
                notifications.showStuckLinkNotification(body: Self.stuckLinkMessage)
            } else {
                notifications.clearStuckLinkNotification()
            }
        case .peersOffline:
            peers.removeAll()
            activeCall = nil
            notifications.clearIncomingCallNotification()
        case .pingReceived(let from, let message):
            isRinging = true
            notifications.startRinging()
            notifications.showPingNotification(title: "Ringing from \(from)", body: message)
            lastFeedback = "Ringing from \(from)"
        case .pongReceived(let from, let message):
            lastFeedback = "\(from): \(message)"
        case .clipboardTextReceived(let from, let text, let hash, let forceNotify):
            if preferences.autoSyncEnabled && preferences.syncText || forceNotify {
                clipboardWriter.writeText(text, hash: hash)
                let preview = String(text.prefix(120))
                appendHistory(TransferRecord(
                    id: UUID().uuidString,
                    direction: .incoming,
                    kind: .clipboardTextLarge,
                    fileName: "Clipboard Text",
                    mimeType: "text/plain",
                    totalBytes: Int64(text.utf8.count),
                    transferredBytes: Int64(text.utf8.count),
                    status: .completed,
                    textPreview: text
                ))
                lastFeedback = "Received text from \(from)."
                if forceNotify {
                    notifications.notify(title: "Clipboard from \(from)", body: preview, sound: false)
                }
            }
        case .clipboardRequested(let from):
            if let snapshot = clipboardMonitor.captureCurrentSnapshot(respectAutoSyncFlags: false) {
                lastFeedback = "Sending Mac clipboard to \(from)..."
                Task { await sendSnapshot(snapshot, forceNotify: true) }
            } else {
                lastFeedback = "\(from) requested clipboard, but Mac clipboard is empty."
            }
        case .notificationMirrorReceived(_, let payload):
            guard preferences.syncNotifications else { return }
            let trimmedTitle = payload.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let title: String
            if trimmedTitle.isEmpty || trimmedTitle.caseInsensitiveCompare(payload.appName) == .orderedSame {
                title = payload.appName
            } else {
                title = "\(payload.appName) • \(trimmedTitle)"
            }
            let body = payload.body.isEmpty ? payload.title : payload.body
            let iconData = payload.appIconBase64.flatMap { Data(base64Encoded: $0) }
            notifications.notifyMirrored(id: payload.id, title: title, body: body, appName: payload.appName, iconPngData: iconData)
        case .callStateReceived(_, let payload):
            if payload.state == "idle" {
                activeCall = nil
                notifications.clearIncomingCallNotification()
                lastFeedback = "Call ended."
            } else {
                activeCall = payload
                if payload.state == "ringing" {
                    let caller = payload.contactName ?? ""
                    notifications.showIncomingCallNotification(caller: caller, number: payload.number)
                    lastFeedback = "Incoming call: \(caller.isEmpty ? (payload.number.isEmpty ? "Unknown" : payload.number) : caller)"
                } else {
                    notifications.clearIncomingCallNotification()
                    lastFeedback = "On call: \(payload.contactName ?? payload.number)"
                }
            }
        case .callActionReceived:
            break
        case .smsReceived(_, let payload):
            recentSms.insert(payload, at: 0)
            if recentSms.count > 30 { recentSms = Array(recentSms.prefix(30)) }
            notifications.showSmsNotification(
                id: payload.id,
                sender: payload.sender,
                contactName: payload.contactName,
                body: payload.body
            )
            lastFeedback = "SMS from \(payload.contactName ?? payload.sender)"
        case .smsSendRequested:
            break
        case .smsSendResultReceived(_, let payload):
            lastFeedback = payload.success ? "SMS sent!" : "SMS failed: \(payload.error ?? "Unknown error")"
        case .mediaStreamRequested(_, let payload):
            Task {
                await cameraMic.startStreaming(mode: payload.mode, iceConfig: currentIceConfig())
            }
        case .mediaStreamStopped(_, let payload):
            Task {
                await cameraMic.handleRemoteStop(payload)
            }
        case .mediaOfferReceived(_, let payload):
            let includesMic = (payload.mode == "mic" || payload.mode == "both")
            let includesVideo = payload.hasVideo
            Task {
                await cameraMic.handleRemoteOffer(payload, iceConfig: currentIceConfig())
                if includesVideo {
                    shouldOpenCameraPopout = true
                }
                if includesMic {
                    refreshVirtualMicStatus()
                    let hideGuide = UserDefaults.standard.bool(forKey: "beamlink.hidePhoneMicSetupGuide")
                    if !hideGuide && !isPhoneMicDefaultInput && virtualMicName != nil {
                        shouldOpenPhoneMicGuide = true
                    }
                }
            }
        case .mediaAnswerReceived(_, let payload):
            cameraMic.handleRemoteAnswer(payload)
        case .mediaIceReceived(_, let payload):
            cameraMic.handleRemoteIce(payload)
        case .fileListRequested(_, let payload):
            let isExplicitPermissionRequest = payload.path.hasPrefix("__REQUEST_PERM__:")
            let actualPath = isExplicitPermissionRequest
                ? String(payload.path.dropFirst("__REQUEST_PERM__:".count))
                : payload.path
            let folderName = URL(fileURLWithPath: actualPath).lastPathComponent
            let displayName = folderName.isEmpty ? "Mac" : folderName
            let finishedLock = NSLock()
            var finished = false
            // If listing blocks > 0.6s on macOS TCC folder permission prompt, notify Android immediately
            if !actualPath.isEmpty {
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    finishedLock.lock()
                    let stillRunning = !finished
                    finishedLock.unlock()
                    guard stillRunning else { return }
                    let promptPayload = FileListResponsePayload(
                        requestId: payload.requestId,
                        path: actualPath,
                        entries: [],
                        error: "__PERMISSION_PROMPT__:\(displayName)"
                    )
                    Task { [weak self] in
                        await self?.engine.sendFileListResponse(promptPayload)
                    }
                }
            }
            let normalizedReq = FileListRequestPayload(requestId: payload.requestId, path: actualPath)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let response = Self.buildLocalFileListResponse(request: normalizedReq)
                finishedLock.lock()
                finished = true
                finishedLock.unlock()
                if isExplicitPermissionRequest,
                   let err = response.error,
                   err.hasPrefix("__PERMISSION_DENIED__:") {
                    DispatchQueue.main.async { [weak self] in
                        self?.openFilesPrivacySettings()
                        self?.notifications.notify(
                            title: "Folder Permission Needed",
                            body: "Enable “\(displayName)” for BeamLink in System Settings › Privacy & Security › Files and Folders.",
                            sound: true
                        )
                    }
                }
                Task { [weak self] in
                    await self?.engine.sendFileListResponse(response)
                }
            }
        case .fileListReceived(_, let payload):
            isLoadingRemoteFiles = false
            remoteFilePath = payload.path
            remoteFileEntries = payload.entries
            remoteFileError = payload.error
        case .fileDownloadRequested(_, let payload):
            let url = URL(fileURLWithPath: payload.path).standardizedFileURL
            guard Self.isAllowedLocalPath(url), FileManager.default.fileExists(atPath: url.path) else {
                lastFeedback = "Denied remote file request."
                return
            }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            lastFeedback = "Sending \(url.lastPathComponent)..."
            Task { [weak self] in
                try? await self?.engine.sendFile(
                    fileURL: url,
                    kind: mime.hasPrefix("image/") || mime.hasPrefix("video/") ? .shareMedia : .shareFile,
                    fileName: url.lastPathComponent,
                    mimeType: mime,
                    putInClipboard: false
                )
            }
        case .transferStarted(let record):
            activeTransfers.removeAll { $0.id == record.id }
            activeTransfers.insert(record, at: 0)
            if record.kind != .voiceNote {
                let verb = record.direction == .outgoing ? "Sending" : "Receiving"
                notifications.showTransferProgress(
                    id: record.id,
                    title: "\(verb) \(record.fileName)",
                    body: "\(formatBytes(record.totalBytes)) • Track progress in BeamLink",
                    progress: 0
                )
                lastNotifiedProgress[record.id] = (Date(), 0)
            }
        case .transferProgress(let id, let bytes, _):
            // Update in-popover progress bar only — macOS re-banners every UNNotificationRequest update,
            // so posting progress notifications repeatedly spams the user during large transfers.
            if let idx = activeTransfers.firstIndex(where: { $0.id == id }) {
                activeTransfers[idx].transferredBytes = bytes
            }
        case .transferCompleted(let completed, let from):
            activeTransfers.removeAll { $0.id == completed.transferId }
            lastNotifiedProgress.removeValue(forKey: completed.transferId)
            if completed.kind == .voiceNote {
                voiceTalk.playIncoming(fileURL: completed.fileURL)
                isVoicePlaying = voiceTalk.isPlaying
                lastFeedback = "Playing voice message from \(from)…"
                return
            }
            var preview: String?
            if completed.kind == .clipboardTextLarge,
               let text = try? String(contentsOf: completed.fileURL, encoding: .utf8) {
                clipboardWriter.writeText(text)
                preview = text
            } else if completed.putInClipboard || completed.mimeType.hasPrefix("image/") {
                if completed.mimeType.hasPrefix("image/") {
                    clipboardWriter.writeImage(fileURL: completed.fileURL)
                } else {
                    clipboardWriter.writeFileURL(completed.fileURL)
                }
            }
            let record = TransferRecord(
                id: completed.transferId,
                direction: .incoming,
                kind: completed.kind,
                fileName: completed.fileName,
                mimeType: completed.mimeType,
                totalBytes: completed.totalBytes,
                transferredBytes: completed.totalBytes,
                status: .completed,
                localFilePath: completed.fileURL.path,
                textPreview: preview
            )
            appendHistory(record)
            lastFeedback = "Received \(completed.fileName) from \(from)."
            notifications.finishTransferNotification(
                id: completed.transferId,
                title: "Received from \(from)",
                body: "\(completed.fileName) (\(formatBytes(completed.totalBytes)))",
                sound: false,
                filePath: completed.fileURL.path
            )
        case .outgoingCompleted(let id):
            lastNotifiedProgress.removeValue(forKey: id)
            if let idx = activeTransfers.firstIndex(where: { $0.id == id }) {
                var finished = activeTransfers.remove(at: idx)
                if finished.kind == .voiceNote {
                    lastFeedback = "Voice message sent."
                    return
                }
                finished.transferredBytes = finished.totalBytes
                finished.status = .completed
                appendHistory(finished)
                lastFeedback = "Sent \(finished.fileName)."
                notifications.finishTransferNotification(
                    id: id,
                    title: "Sent to Android",
                    body: "\(finished.fileName) (\(formatBytes(finished.totalBytes)))",
                    sound: false
                )
            }
        case .transferCancelled(let id, _):
            lastNotifiedProgress.removeValue(forKey: id)
            let cancelledName = activeTransfers.first(where: { $0.id == id })?.fileName
            activeTransfers.removeAll { $0.id == id }
            notifications.dismissTransferNotification(id: id)
            lastFeedback = cancelledName != nil ? "Cancelled \(cancelledName!)." : "Transfer cancelled."
        case .rtcOfferReceived(let from, let offer):
            let ice = currentIceConfig()
            lastFeedback = "Incoming screen share from \(from)..."
            shouldOpenScreenShareWindow = true
            Task { await screenShare.handleRemoteOffer(offer, iceConfig: ice) }
        case .rtcAnswerReceived(_, let answer):
            screenShare.handleRemoteAnswer(answer)
        case .rtcIceReceived(_, let ice):
            screenShare.handleRemoteIce(ice)
        case .screenShareStopped(_, let stop):
            Task { await screenShare.handleRemoteStop(stop) }
        case .screenShareRequested(let from, let req):
            lastFeedback = "\(from) requested your Mac screen."
            startScreenShare(withAudio: req.withAudio)
        case .remoteControlReceived(_, let event):
            MacInputInjector.handle(event)
        case .transferFailed(let id, let reason):
            lastNotifiedProgress.removeValue(forKey: id)
            let failedName = activeTransfers.first(where: { $0.id == id })?.fileName ?? "Transfer"
            activeTransfers.removeAll { $0.id == id }
            lastFeedback = "Transfer failed: \(reason)"
            notifications.finishTransferNotification(
                id: id,
                title: "Transfer failed: \(failedName)",
                body: reason,
                sound: false
            )
        case .statusError(let msg):
            statusDetail = msg
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    private func appendHistory(_ record: TransferRecord) {
        recentTransfers.removeAll { $0.id == record.id }
        recentTransfers.insert(record, at: 0)
        if recentTransfers.count > Self.maxHistoryCount {
            recentTransfers = Array(recentTransfers.prefix(Self.maxHistoryCount))
        }
    }

    private func refreshPairingDisplay() {
        guard let secret = masterSecret, let keys = try? KeyDerivation.derive(from: secret) else {
            pairingCode = ""
            fingerprint = "--------"
            return
        }
        pairingCode = PairingCode.encode(secret)
        fingerprint = keys.fingerprint
    }

    private static func readOverridePairingCode() -> String? {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--pair-code"), idx + 1 < args.count {
            return args[idx + 1]
        }
        let dotfile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".beamlink-pair")
        if let text = try? String(contentsOf: dotfile, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix(ProtocolConstants.pairingPrefix) {
                return trimmed
            }
        }
        return nil
    }
}

private struct UncheckedTrackBox: @unchecked Sendable {
    let track: RTCVideoTrack?
}

