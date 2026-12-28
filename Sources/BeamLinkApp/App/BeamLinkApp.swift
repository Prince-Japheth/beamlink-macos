import AppKit
import BeamCore
import BeamPlatform
import BeamRealtime
import SwiftUI

@MainActor
final class BeamLinkAppDelegate: NSObject, NSApplicationDelegate {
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
        seasonIconManager.start()
        if let provider = servicesProvider {
            NSApp.servicesProvider = provider
            NSUpdateDynamicServices()
        }
    }
}

@main
struct BeamLinkApp: App {
    @NSApplicationDelegateAdaptor(BeamLinkAppDelegate.self) private var appDelegate
    @StateObject private var viewModel = AppViewModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(viewModel: viewModel)
                .onAppear {
                    appDelegate.bind(viewModel: viewModel)
                }
        } label: {
            Image(nsImage: viewModel.menuBarImage)
                .accessibilityLabel("BeamLink")
                .onAppear {
                    appDelegate.bind(viewModel: viewModel)
                }
        }
        .menuBarExtraStyle(.window)

        Window("BeamLink", id: "settings") {
            SettingsWindowView(viewModel: viewModel)
                .frame(width: 560, height: 460)
                .onAppear {
                    appDelegate.bind(viewModel: viewModel)
                }
        }
        .windowResizability(.contentSize)

        Window("BeamLink Screen Share", id: "screen-share") {
            ScreenShareViewerWindow(viewModel: viewModel)
        }
        .defaultSize(width: 460, height: 760)
    }
}

