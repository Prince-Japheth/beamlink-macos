import AppKit
import BeamCore
import BeamPlatform
import BeamRealtime
import SwiftUI

@MainActor
final class BeamLinkAppDelegate: NSObject, NSApplicationDelegate {
    let viewModel = AppViewModel()
    private var statusBarController: StatusBarController?
    private var servicesProvider: FinderServicesProvider?
    private let seasonIconManager = SeasonIconManager()
    private var controlObserver: NSObjectProtocol?
    private var shareObserver: NSObjectProtocol?

    func bind(viewModel: AppViewModel) {
        seasonIconManager.start()
        guard servicesProvider == nil else { return }
        let provider = viewModel.makeServicesProvider()
        self.servicesProvider = provider
        NSApp?.servicesProvider = provider
        NSUpdateDynamicServices()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        bind(viewModel: viewModel)
        statusBarController = StatusBarController(viewModel: viewModel)
        viewModel.onOpenPanelRequested = { [weak self] in
            self?.statusBarController?.openPanel()
        }
        controlObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.beamlink.macos.control"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let action = note.userInfo?["action"] as? String ?? ""
            Task { @MainActor [weak self] in
                self?.handleControlAction(action)
            }
        }
        shareObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.beamlink.macos.share"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let filePaths = note.userInfo?["files"] as? [String] ?? []
            let text = note.userInfo?["text"] as? String ?? ""
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !filePaths.isEmpty {
                    let urls = filePaths.map { URL(fileURLWithPath: $0) }
                    self.viewModel.sendFiles(urls)
                } else if !text.isEmpty {
                    self.viewModel.sendText(text)
                }
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "beamlink" {
            let action = url.host?.lowercased() ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            if action == "share", let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                let items = components.queryItems ?? []
                let filePaths = items.filter { $0.name == "file" }.compactMap(\.value).filter { !$0.isEmpty }
                let text = items.first(where: { $0.name == "text" })?.value ?? ""
                if !filePaths.isEmpty {
                    viewModel.sendFiles(filePaths.map { URL(fileURLWithPath: $0) })
                } else if !text.isEmpty {
                    viewModel.sendText(text)
                }
            } else {
                handleControlAction(action)
            }
        }
    }

    private func handleControlAction(_ action: String) {
        switch action {
        case "send-clipboard":
            viewModel.sendClipboardNow()
        case "get-phone-clip":
            viewModel.requestPhoneClipboard()
        case "ping":
            viewModel.sendPing()
        case "open", "":
            statusBarController?.openPanel()
        default:
            statusBarController?.openPanel()
        }
    }
}

private struct CenterSettingsWindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        CenteringView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class CenteringView: NSView {
        private weak var centeredWindow: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window !== centeredWindow else { return }
            centeredWindow = window
            DispatchQueue.main.async { [weak window] in
                guard let window else { return }
                let mouse = NSEvent.mouseLocation
                let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
                guard let visible = screen?.visibleFrame else {
                    window.center()
                    return
                }
                let size = window.frame.size
                let originX = visible.origin.x + floor((visible.width - size.width) / 2.0)
                let originY = visible.origin.y + floor((visible.height - size.height) / 2.0)
                window.setFrameOrigin(NSPoint(x: originX, y: originY))
            }
        }
    }
}

@main
struct BeamLinkApp: App {
    @NSApplicationDelegateAdaptor(BeamLinkAppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsWindowView(viewModel: appDelegate.viewModel)
                .frame(width: 560, height: 520)
                .background(CenterSettingsWindowAccessor())
        }
    }
}

