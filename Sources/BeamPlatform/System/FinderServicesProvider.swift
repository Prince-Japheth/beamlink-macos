import AppKit
import Foundation

/// Native macOS NSServices provider for Finder right-click menus:
/// - "Send File via BeamLink"
/// - "Send Text via BeamLink"
public final class FinderServicesProvider: NSObject, @unchecked Sendable {
    private let onSendFiles: @Sendable ([URL]) -> Void
    private let onSendText: @Sendable (String) -> Void

    public init(
        onSendFiles: @escaping @Sendable ([URL]) -> Void,
        onSendText: @escaping @Sendable (String) -> Void
    ) {
        self.onSendFiles = onSendFiles
        self.onSendText = onSendText
        super.init()
    }

    @objc(sendFilesViaBeamLink:userData:error:)
    public func sendFilesViaBeamLink(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls = extractFileURLs(from: pboard)
        guard !urls.isEmpty else {
            error.pointee = "No regular files were provided to BeamLink."
            return
        }
        onSendFiles(urls)
    }

    @objc(sendTextViaBeamLink:userData:error:)
    public func sendTextViaBeamLink(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        guard let text = pboard.string(forType: .string), !text.isEmpty else {
            error.pointee = "No text was provided to BeamLink."
            return
        }
        onSendText(text)
    }

    private func extractFileURLs(from pboard: NSPasteboard) -> [URL] {
        var candidates: [URL] = []
        if let objects = pboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] {
            candidates.append(contentsOf: objects)
        }
        if candidates.isEmpty,
           let paths = pboard.propertyList(
               forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")
           ) as? [String] {
            candidates.append(contentsOf: paths.map { URL(fileURLWithPath: $0) })
        }

        // Keep only existing non-directory files (de-duplicated)
        var seen = Set<String>()
        var files: [URL] = []
        for url in candidates where url.isFileURL {
            let path = url.standardizedFileURL.path
            guard !seen.contains(path) else { continue }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue {
                seen.insert(path)
                files.append(url)
            }
        }
        return files
    }
}

