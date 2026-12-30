import AppKit
import BeamClipCore
import Combine
import SwiftUI

private final class EmbeddedClipPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Hosts BeamClip as a menu bar paperclip icon inside BeamLink whenever standalone
/// `com.beamlink.beamclip` is NOT running, so users get the exact same menu bar
/// clipboard experience either way with zero duplicate icons.
@MainActor
final class EmbeddedClipStatusController: NSObject {
    private static let standaloneBundleID = "com.beamlink.beamclip"
    private let viewModel: AppViewModel
    private var statusItem: NSStatusItem?
    private var panel: EmbeddedClipPanel?
    private var hostingView: NSHostingView<AnyView>?
    private var store: ClipboardHistoryStore?
    private var cancellables = Set<AnyCancellable>()
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []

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
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 480),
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

        let hv = NSHostingView(rootView: AnyView(EmptyView()))
        hv.wantsLayer = true
        hv.layer?.backgroundColor = NSColor.clear.cgColor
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
        updateButtonTitle()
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
        guard let panel, let hostingView, let button = statusItem?.button, let btnWin = button.window else { return }
        store?.reloadFromDisk()
        let content = ClipboardTabView(viewModel: viewModel)
            .frame(width: 560, height: 460)
            .background(EmbeddedClipGlassBackground(cornerRadius: 24))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 0.75)
                    .allowsHitTesting(false)
            )
            .padding(EdgeInsets(top: 5, leading: 6, bottom: 8, trailing: 6))

        hostingView.rootView = AnyView(content)
        hostingView.layoutSubtreeIfNeeded()
        let size = NSSize(width: 572, height: 473)
        let btnRect = btnWin.convertToScreen(button.convert(button.bounds, to: nil))
        let screenFrame = NSScreen.screens.first(where: { $0.frame.intersects(btnRect) })?.frame
            ?? NSScreen.main?.frame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var originX = btnRect.minX - 6
        originX = min(max(originX, screenFrame.minX + 4), max(screenFrame.minX, screenFrame.maxX - size.width - 4))
        let originY = btnRect.minY - size.height
        hostingView.frame = NSRect(origin: .zero, size: size)
        panel.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: size), display: true, animate: false)
        panel.orderFrontRegardless()
        panel.makeKey()
        button.highlight(true)
        installMonitors()
    }

    private func closePanel() {
        removeMonitors()
        if panel?.isVisible == true {
            panel?.orderOut(nil)
        }
        statusItem?.button?.highlight(false)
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

private struct EmbeddedClipGlassBackground: NSViewRepresentable {
    var cornerRadius: CGFloat = 24
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        v.alphaValue = 1.0
        v.wantsLayer = true
        v.layer?.cornerRadius = cornerRadius
        v.layer?.cornerCurve = .continuous
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        v.alphaValue = 1.0
        v.layer?.cornerRadius = cornerRadius
        v.layer?.cornerCurve = .continuous
    }
}
