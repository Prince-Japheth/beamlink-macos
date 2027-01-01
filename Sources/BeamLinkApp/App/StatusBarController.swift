import AppKit
import Combine
import SwiftUI

private final class FloatingGlassPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Manages the menu bar status item, borderless transparent Liquid Glass panel,
/// and dedicated Settings / Screen Share windows with zero external window box or shadow.
@MainActor
final class StatusBarController: NSObject, NSWindowDelegate {
    private let viewModel: AppViewModel
    private let statusItem: NSStatusItem
    private let panel: FloatingGlassPanel
    private let hostingView: NSHostingView<MenuBarPopoverView>

    private let permissionGuideWindowController = PermissionGuideWindowController()
    private var settingsWindow: NSWindow?
    private var screenShareWindow: NSWindow?
    private var cameraPopoutWindow: NSWindow?
    private var phoneMicGuideWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var embeddedClipStatusController: EmbeddedClipStatusController?
    private var cancellables = Set<AnyCancellable>()
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var isResizing = false

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.panel = FloatingGlassPanel(
            contentRect: NSRect(x: 0, y: 0, width: 368, height: 420),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.hostingView = NSHostingView(
            rootView: MenuBarPopoverView(viewModel: viewModel)
        )
        super.init()

        configurePanel()
        configureStatusItem()
        viewModel.onShowPermissionGuide = { [weak self] kind in
            self?.permissionGuideWindowController.show(kind)
        }
        bindViewModel()
        embeddedClipStatusController = EmbeddedClipStatusController(viewModel: viewModel)
    }

    private func configurePanel() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.delegate = self

        let rootView = MenuBarPopoverView(
            viewModel: viewModel,
            onOpenSettings: { [weak self] in self?.openSettings() },
            onOpenAbout: { [weak self] in self?.openAbout() },
            onOpenScreenShare: { [weak self] in self?.openScreenShare() },
            onClosePanel: { [weak self] in self?.closePanel() },
            onContentSizeChanged: { [weak self] in self?.scheduleResizePanelToFit() }
        )
        hostingView.rootView = rootView
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.masksToBounds = false
        hostingView.translatesAutoresizingMaskIntoConstraints = true
        hostingView.autoresizingMask = []

        panel.contentView = hostingView
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.image = viewModel.menuBarImage
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel("BeamLink")
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func bindViewModel() {
        viewModel.$connectionState
            .combineLatest(viewModel.$peers)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                guard let self else { return }
                self.statusItem.button?.image = self.viewModel.menuBarImage
            }
            .store(in: &cancellables)

        viewModel.$shouldOpenScreenShareWindow
            .receive(on: RunLoop.main)
            .sink { [weak self] shouldOpen in
                guard let self, shouldOpen else { return }
                self.viewModel.shouldOpenScreenShareWindow = false
                self.openScreenShare()
            }
            .store(in: &cancellables)

        viewModel.$shouldOpenCameraPopout
            .receive(on: RunLoop.main)
            .sink { [weak self] shouldOpen in
                guard let self, shouldOpen else { return }
                self.viewModel.shouldOpenCameraPopout = false
                self.openCameraPopout()
            }
            .store(in: &cancellables)

        viewModel.$shouldOpenPhoneMicGuide
            .receive(on: RunLoop.main)
            .sink { [weak self] shouldOpen in
                guard let self, shouldOpen else { return }
                self.viewModel.shouldOpenPhoneMicGuide = false
                self.openPhoneMicGuide()
            }
            .store(in: &cancellables)

        viewModel.$cameraMicRole
            .receive(on: RunLoop.main)
            .sink { [weak self] role in
                guard let self else { return }
                if role == .idle {
                    self.phoneMicGuideWindow?.close()
                }
            }
            .store(in: &cancellables)
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        togglePanel()
    }

    func togglePanel() {
        if panel.isVisible {
            closePanel()
        } else {
            openPanel()
        }
    }

    func openPanel() {
        viewModel.refreshPhoneStatus()
        resizePanelToFit(anchorToStatusButton: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        statusItem.button?.highlight(true)
        installMonitors()
    }

    func closePanel() {
        removeMonitors()
        if panel.isVisible {
            panel.orderOut(nil)
        }
        statusItem.button?.highlight(false)
    }

    private func centerWindowOnActiveScreen(_ window: NSWindow) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? statusItem.button?.window?.screen
            ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            window.center()
            return
        }
        let size = window.frame.size
        let originX = visible.origin.x + floor((visible.width - size.width) / 2.0)
        let originY = visible.origin.y + floor((visible.height - size.height) / 2.0)
        window.setFrameOrigin(NSPoint(x: originX, y: originY))
    }

    func openSettings() {
        closePanel()
        if settingsWindow == nil {
            let hosting = NSHostingController(
                rootView: SettingsWindowView(viewModel: viewModel)
                    .frame(width: 560, height: 520)
            )
            let window = NSWindow(contentViewController: hosting)
            window.title = "BeamLink"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.setContentSize(NSSize(width: 560, height: 520))
            window.isReleasedWhenClosed = false
            window.delegate = self
            settingsWindow = window
        }
        if let window = settingsWindow {
            centerWindowOnActiveScreen(window)
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func openAbout() {
        closePanel()
        if aboutWindow == nil {
            let hosting = NSHostingController(rootView: BeamLinkAboutView())
            hosting.safeAreaRegions = []
            let window = NSWindow(contentViewController: hosting)
            window.title = "About BeamLink"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.setContentSize(NSSize(width: 290, height: 275))
            window.isReleasedWhenClosed = false
            window.delegate = self
            aboutWindow = window
        }
        if let window = aboutWindow {
            window.setContentSize(NSSize(width: 290, height: 275))
            window.layoutIfNeeded()
            centerWindowOnActiveScreen(window)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    func openScreenShare() {
        closePanel()
        if screenShareWindow == nil {
            let hosting = NSHostingController(
                rootView: ScreenShareViewerWindow(
                    viewModel: viewModel,
                    onDismiss: { [weak self] in self?.closeScreenShare() }
                )
            )
            let window = NSWindow(contentViewController: hosting)
            window.title = "BeamLink Screen Share"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 340, height: 780))
            window.contentMinSize = NSSize(width: 260, height: 320)
            window.isReleasedWhenClosed = false
            window.center()
            window.delegate = self
            screenShareWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        screenShareWindow?.makeKeyAndOrderFront(nil)
    }

    func closeScreenShare() {
        screenShareWindow?.orderOut(nil)
        if settingsWindow?.isVisible != true {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func openCameraPopout() {
        if cameraPopoutWindow == nil {
            let hosting = NSHostingController(
                rootView: CameraPopoutWindowView(viewModel: viewModel)
                    .frame(minWidth: 320, minHeight: 180)
            )
            let window = NSWindow(contentViewController: hosting)
            window.title = "BeamLink Phone Camera"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 640, height: 360))
            window.contentMinSize = NSSize(width: 320, height: 180)
            window.backgroundColor = .black
            window.level = .floating
            window.isReleasedWhenClosed = false
            window.center()
            window.delegate = self
            cameraPopoutWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        cameraPopoutWindow?.makeKeyAndOrderFront(nil)
    }

    func openPhoneMicGuide() {
        if phoneMicGuideWindow == nil {
            let hosting = NSHostingController(
                rootView: PhoneMicGuideWindowView(viewModel: viewModel) { [weak self] in
                    self?.phoneMicGuideWindow?.close()
                }
            )
            let window = NSWindow(contentViewController: hosting)
            window.title = "BeamLink Phone Mic"
            window.styleMask = [.titled, .closable]
            window.level = .floating
            window.isReleasedWhenClosed = false
            window.setContentSize(hosting.view.fittingSize)
            window.center()
            window.delegate = self
            phoneMicGuideWindow = window
        }
        phoneMicGuideWindow?.center()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        phoneMicGuideWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let win = notification.object as? NSWindow else { return }
        if win === screenShareWindow || win === settingsWindow || win === aboutWindow || win === cameraPopoutWindow || win === phoneMicGuideWindow {
            let anyVisible = (screenShareWindow?.isVisible == true && win !== screenShareWindow)
                || (settingsWindow?.isVisible == true && win !== settingsWindow)
                || (aboutWindow?.isVisible == true && win !== aboutWindow)
                || (cameraPopoutWindow?.isVisible == true && win !== cameraPopoutWindow)
                || (phoneMicGuideWindow?.isVisible == true && win !== phoneMicGuideWindow)
            if !anyVisible {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    private func scheduleResizePanelToFit() {
        guard !isResizing else { return }
        isResizing = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isResizing = false
            guard self.panel.isVisible else { return }
            self.resizePanelToFit(anchorToStatusButton: false)
        }
    }

    private func resizePanelToFit(anchorToStatusButton: Bool) {
        hostingView.layoutSubtreeIfNeeded()
        let fitted = hostingView.fittingSize
        let targetWidth = max(340, ceil(fitted.width))
        let targetHeight = max(120, ceil(fitted.height))
        let targetSize = NSSize(width: targetWidth, height: targetHeight)

        let buttonScreenRect: NSRect? = statusItem.button.flatMap { button in
            guard let btnWindow = button.window else { return nil }
            return btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
        }

        let visibleFrame: NSRect = {
            if let btnRect = buttonScreenRect,
               let screen = NSScreen.screens.first(where: { $0.frame.intersects(btnRect) }) {
                return screen.visibleFrame
            }
            return NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        }()

        var originX: CGFloat
        var topY: CGFloat
        if anchorToStatusButton, let btnRect = buttonScreenRect {
            originX = btnRect.midX - targetSize.width / 2
            topY = btnRect.minY
        } else {
            originX = panel.frame.origin.x
            topY = panel.frame.maxY
        }

        let maxOriginX = visibleFrame.maxX - targetSize.width - 4
        let minOriginX = visibleFrame.minX + 4
        if maxOriginX >= minOriginX {
            originX = min(max(originX, minOriginX), maxOriginX)
        } else {
            originX = visibleFrame.minX
        }
        let originY = topY - targetSize.height
        let newFrame = NSRect(origin: NSPoint(x: originX, y: originY), size: targetSize)

        hostingView.frame = NSRect(origin: .zero, size: targetSize)
        if abs(panel.frame.width - newFrame.width) > 0.5 ||
            abs(panel.frame.height - newFrame.height) > 0.5 ||
            abs(panel.frame.origin.x - newFrame.origin.x) > 0.5 ||
            abs(panel.frame.origin.y - newFrame.origin.y) > 0.5 {
            panel.setFrame(newFrame, display: true, animate: false)
        }
    }

    private func installMonitors() {
        removeMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.panel.isVisible else { return }
                let mouseLoc = NSEvent.mouseLocation
                if self.panel.frame.contains(mouseLoc) {
                    return
                }
                if let button = self.statusItem.button,
                   let btnWindow = button.window {
                    let btnRect = btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
                    if btnRect.contains(mouseLoc) {
                        return
                    }
                }
                self.closePanel()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, let self, self.panel.isVisible {
                self.closePanel()
                return nil
            }
            return event
        }
    }

    private func removeMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }
}

