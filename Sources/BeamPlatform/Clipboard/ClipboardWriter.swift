import AppKit
import Foundation
import BeamCore

@MainActor
public final class ClipboardWriter {
    private let pasteboard: NSPasteboard
    private let guardState: ClipboardSyncGuard

    public init(pasteboard: NSPasteboard = .general, guardState: ClipboardSyncGuard) {
        self.pasteboard = pasteboard
        self.guardState = guardState
    }

    public func writeText(_ text: String, hash: String? = nil) {
        let computedHash = hash ?? Data(text.utf8).sha256Hex
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        guardState.markRemoteApplied(hash: computedHash, changeCount: pasteboard.changeCount)
    }

    public func writeImage(fileURL: URL) {
        guard let data = try? Data(contentsOf: fileURL) else {
            writeFileURL(fileURL)
            return
        }
        let hash = data.sha256Hex
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        let ext = fileURL.pathExtension.lowercased()
        if ext == "png" {
            item.setData(data, forType: .png)
        } else if let image = NSImage(data: data),
                  let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let png = bitmap.representation(using: .png, properties: [:]) {
            item.setData(png, forType: .png)
        }
        // Only attach TIFF if image dimensions are reasonable to avoid RAM spikes.
        if let image = NSImage(data: data),
           image.size.width <= 4096,
           image.size.height <= 4096,
           let tiff = image.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        item.setString(fileURL.absoluteString, forType: .fileURL)
        pasteboard.writeObjects([item])
        guardState.markRemoteApplied(hash: hash, changeCount: pasteboard.changeCount)
    }

    public func writeFileURL(_ fileURL: URL) {
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let hash = "file:\(fileURL.path):\(size)"
        pasteboard.clearContents()
        pasteboard.writeObjects([fileURL as NSURL])
        guardState.markRemoteApplied(hash: hash, changeCount: pasteboard.changeCount)
    }
}

