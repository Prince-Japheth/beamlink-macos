import AppKit
import BeamClipCore
import BeamClipUI
import Combine
import SwiftUI

private final class EmbeddedClipPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Hosts the **exact** BeamClip menu bar paperclip icon, popover (`BeamClipPopoverView`),
/// Preferences (`BeamClipPreferencesView`), and About (`BeamClipAboutView`) inside BeamLink
/// whenever standalone `com.beamlink.beamclip` is NOT running.
@MainActor
final class EmbeddedClipStatusController: NSObject, NSWindowDelegate {
    private static let standaloneBundleID = "com.beamlink.beamclip"
    private let viewModel: AppViewModel
    private var statusItem: NSStatusItem?
    private var panel: EmbeddedClipPanel?
    private var hostingView: NSHostingView<AnyView>?
    private var preferencesWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var store: ClipboardHistoryStore?
    private var cancellables = Set<AnyCancellable>()
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var openToken = UUID()

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        super.init()
        observeStandaloneApp()
        syncAvailability()
    }

    private var isStandaloneRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.standaloneBundleID).isEmpty
    }

    private func observeStandaloneApp() {
        let nc = NSWorkspace.shared.notificationCenter
        let onLaunch = nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.syncAvailability() }
        }
        let onTerm = nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.syncAvailability() }
        }
        workspaceObservers = [onLaunch, onTerm]
    }

    private func syncAvailability() {
        if isStandaloneRunning {
            teardownStatusItem()
        } else if statusItem == nil {
            setupStatusItem()
        }
    }

    private func setupStatusItem() {
        let s = ClipboardHistoryStore(appFolderName: "BeamClip", monitorPasteboard: true)
        self.store = s

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item

        let p = EmbeddedClipPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 500),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.acceptsMouseMovedEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.isMovable = false
        p.hidesOnDeactivate = false
        p.delegate = self

        let hv = NSHostingView(rootView: AnyView(EmptyView()))
        hv.wantsLayer = true
        hv.layer?.backgroundColor = NSColor.clear.cgColor
        hv.layer?.masksToBounds = false
        p.contentView = hv
        self.panel = p
        self.hostingView = hv

        s.$menuBarRecentTitle
            .combineLatest(s.$settings)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.updateButtonTitle()
            }
            .store(in: &cancellables)

        s.$showPreviewPane
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.rebuildRootView()
                if self.panel?.isVisible == true {
                    self.positionPanel(anchorToStatusButton: false)
                }
            }
            .store(in: &cancellables)

        rebuildRootView()
        updateButtonTitle()
    }

    private func rebuildRootView() {
        guard let store, let hostingView else { return }
        let width: CGFloat = store.showPreviewPane ? 660 : 420
        let root = BeamClipPopoverView(
            store: store,
            openToken: openToken,
            onOpenPreferences: { [weak self] in self?.openPreferences() },
            onOpenAbout: { [weak self] in self?.openAbout() },
            onClosePanel: { [weak self] in self?.closePanel() }
        )
        .frame(width: width, height: 490)
        .padding(EdgeInsets(top: 5, leading: 6, bottom: 8, trailing: 6))
        hostingView.rootView = AnyView(root)
    }

    private func teardownStatusItem() {
        closePanel()
        cancellables.removeAll()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        panel = nil
        hostingView = nil
        store?.stopMonitoring()
        store = nil
    }

    private func updateButtonTitle() {
        guard let button = statusItem?.button, let store else { return }
        if store.settings.showMenuIcon {
            let img = NSImage(systemSymbolName: "paperclip", accessibilityDescription: "BeamClip")
            img?.isTemplate = true
            button.image = img
            button.imagePosition = .imageLeading
        } else {
            button.image = nil
            button.imagePosition = .noImage
        }
        if let recent = store.menuBarRecentTitle, !recent.isEmpty {
            button.title = " \(recent)"
        } else {
            button.title = ""
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if panel?.isVisible == true {
            closePanel()
        } else {
            openPanel()
        }
    }

    private func openPanel() {
        guard let panel, let store else { return }
        openToken = UUID()
        store.reloadFromDisk()
        store.showPreviewPane = store.settings.openPreviewAutomatically
        rebuildRootView()
        positionPanel(anchorToStatusButton: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        statusItem?.button?.highlight(true)
        installMonitors()
    }

    private func closePanel() {
        removeMonitors()
        if panel?.isVisible == true {
            panel?.orderOut(nil)
        }
        statusItem?.button?.highlight(false)
    }

    private func positionPanel(anchorToStatusButton: Bool) {
        guard let panel, let hostingView else { return }
        hostingView.layoutSubtreeIfNeeded()
        let fitted = hostingView.fittingSize
        let targetWidth = max(420, ceil(fitted.width))
        let targetHeight = max(200, ceil(fitted.height))
        let targetSize = NSSize(width: targetWidth, height: targetHeight)

        let buttonScreenRect: NSRect? = statusItem?.button.flatMap { button in
            guard let btnWindow = button.window else { return nil }
            return btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
        }
        let screenFrame: NSRect = {
            if let btnRect = buttonScreenRect,
               let screen = NSScreen.screens.first(where: { $0.frame.intersects(btnRect) }) {
                return screen.frame
            }
            return NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        }()

        var originX: CGFloat
        var topY: CGFloat
        if anchorToStatusButton, let btnRect = buttonScreenRect {
            originX = btnRect.minX - 6
            topY = btnRect.minY
        } else {
            originX = panel.frame.origin.x
            topY = panel.frame.maxY
        }

        let maxOriginX = screenFrame.maxX - targetSize.width - 4
        let minOriginX = screenFrame.minX + 4
        if maxOriginX >= minOriginX {
            originX = min(max(originX, minOriginX), maxOriginX)
        } else {
            originX = screenFrame.minX
        }
        let originY = topY - targetSize.height
        hostingView.frame = NSRect(origin: .zero, size: targetSize)
        panel.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: targetSize), display: true, animate: false)
    }

    private func centerWindow(_ window: NSWindow) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            window.center()
            return
        }
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(
            x: visible.origin.x + floor((visible.width - size.width) / 2),
            y: visible.origin.y + floor((visible.height - size.height) / 2)
        ))
    }

    private func openPreferences() {
        guard let store else { return }
        closePanel()
        if preferencesWindow == nil {
            let hosting = NSHostingController(rootView: BeamClipPreferencesView(store: store))
            let win = NSWindow(contentViewController: hosting)
            win.title = "BeamClip Preferences"
            win.styleMask = [.titled, .closable, .miniaturizable]
            win.setContentSize(NSSize(width: 520, height: 470))
            win.isReleasedWhenClosed = false
            win.delegate = self
            preferencesWindow = win
        }
        if let win = preferencesWindow {
            win.setContentSize(NSSize(width: 520, height: 470))
            win.layoutIfNeeded()
            centerWindow(win)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            DispatchQueue.main.async { [weak self, weak win] in
                guard let self, let win else { return }
                self.centerWindow(win)
            }
        }
    }

    private func openAbout() {
        closePanel()
        if aboutWindow == nil {
            let hosting = NSHostingController(rootView: BeamClipAboutView())
            hosting.safeAreaRegions = []
            let win = NSWindow(contentViewController: hosting)
            win.title = "About BeamClip"
            win.styleMask = [.titled, .closable, .fullSizeContentView]
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isMovableByWindowBackground = true
            win.isOpaque = false
            win.backgroundColor = .clear
            win.setContentSize(NSSize(width: 290, height: 275))
            win.isReleasedWhenClosed = false
            win.delegate = self
            aboutWindow = win
        }
        if let win = aboutWindow {
            win.setContentSize(NSSize(width: 290, height: 275))
            win.layoutIfNeeded()
            centerWindow(win)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
        }
    }

    private func installMonitors() {
        removeMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                let loc = NSEvent.mouseLocation
                if panel.frame.contains(loc) { return }
                if let btn = self.statusItem?.button, let w = btn.window {
                    let r = w.convertToScreen(btn.convert(btn.bounds, to: nil))
                    if r.contains(loc) { return }
                }
                self.closePanel()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            if ev.keyCode == 53, let self, self.panel?.isVisible == true {
                self.closePanel()
                return nil
            }
            return ev
        }
    }

    private func removeMonitors() {
        if let m = globalMouseMonitor {
            NSEvent.removeMonitor(m)
            globalMouseMonitor = nil
        }
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
    }
}
