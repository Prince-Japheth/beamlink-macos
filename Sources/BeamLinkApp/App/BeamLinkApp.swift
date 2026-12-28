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

