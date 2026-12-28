import AppKit
import SwiftUI

/// Loads monochrome Iconsax Linear SVGs from the app bundle (Resources/Icons/*.svg)
/// and renders them as native macOS template images so they adapt cleanly to Light & Dark Mode.
@MainActor
public enum IconsaxLoader {
    private static var cache: [String: NSImage] = [:]

    public static func image(named name: String, size: CGFloat = 15) -> NSImage? {
        if let cached = cache[name] {
            let copy = cached.copy() as? NSImage ?? cached
            copy.size = NSSize(width: size, height: size)
            return copy
        }
        let candidates: [URL] = [
            Bundle.main.resourceURL?.appendingPathComponent("Icons/\(name).svg"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources/Icons/\(name).svg")
        ].compactMap { $0 }

        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let img = NSImage(contentsOf: url) {
                img.isTemplate = true
                img.size = NSSize(width: size, height: size)
                cache[name] = img
                return img
            }
        }
        return nil
    }
}

public struct IconsaxIcon: View {
    public let name: String
    public var size: CGFloat

    public init(_ name: String, size: CGFloat = 14) {
        self.name = name
        self.size = size
    }

    public var body: some View {
        if let nsImage = IconsaxLoader.image(named: name, size: size) {
            Image(nsImage: nsImage)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "square")
                .frame(width: size, height: size)
        }
    }
}
