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
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "beamlink" {
            let action = url.host?.lowercased() ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            handleControlAction(action)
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

@main
struct BeamLinkApp: App {
    @NSApplicationDelegateAdaptor(BeamLinkAppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsWindowView(viewModel: appDelegate.viewModel)
                .frame(width: 560, height: 520)
        }
    }
}

