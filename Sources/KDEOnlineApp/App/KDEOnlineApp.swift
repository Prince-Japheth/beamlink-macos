import KDECore
import KDEPlatform
import KDERealtime
import SwiftUI

@main
struct KDEOnlineApp: App {
    @StateObject private var viewModel = AppViewModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(viewModel: viewModel)
        } label: {
            Label {
                Text("KDE Online")
            } icon: {
                Image(systemName: viewModel.menuBarIconName)
            }
        }
        .menuBarExtraStyle(.window)

        Window("KDE Online", id: "settings") {
            SettingsWindowView(viewModel: viewModel)
                .frame(minWidth: 500, minHeight: 520)
        }
        .windowResizability(.contentSize)
    }
}

