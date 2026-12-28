import BeamCore
import BeamPlatform
import BeamRealtime
import SwiftUI

@main
struct BeamLinkApp: App {
    @StateObject private var viewModel = AppViewModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(viewModel: viewModel)
        } label: {
            Image(nsImage: viewModel.menuBarImage)
                .accessibilityLabel("BeamLink")
        }
        .menuBarExtraStyle(.window)

        Window("BeamLink", id: "settings") {
            SettingsWindowView(viewModel: viewModel)
                .frame(minWidth: 500, minHeight: 520)
        }
        .windowResizability(.contentSize)
    }
}

