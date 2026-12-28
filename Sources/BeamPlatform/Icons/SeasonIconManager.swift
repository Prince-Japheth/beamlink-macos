import AppKit
import BeamCore
import Foundation

/// Automatically updates the BeamLink macOS application icon (Dock, Finder/Notifications)
/// for the current Christian season, listening for midnight day changes.
@MainActor
public final class SeasonIconManager {
    private var dayObserver: NSObjectProtocol?

    public init() {}

    public func start() {
        applyCurrentSeason()
        guard dayObserver == nil else { return }
        dayObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applyCurrentSeason()
            }
        }
    }

    public func applyCurrentSeason(date: Date = Date()) {
        guard let season = ChurchYear.season(on: date) else {
            // Ordinary Time uses the bundled default AppIcon.icns
            if let base = loadIcon(fileName: "AppIcon.png") {
                NSApp?.applicationIconImage = base
            }
            return
        }
        if let seasonal = loadIcon(fileName: "Seasons/\(season.rawValue).png") {
            NSApp?.applicationIconImage = seasonal
        }
    }

    private func loadIcon(fileName: String) -> NSImage? {
        let candidates: [URL] = [
            Bundle.main.resourceURL?.appendingPathComponent(fileName),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources/\(fileName)")
        ].compactMap { $0 }

        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let img = NSImage(contentsOf: url) {
                return img
            }
        }
        return nil
    }
}
