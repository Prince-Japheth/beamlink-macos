import AppKit
import Foundation
import UniformTypeIdentifiers

@objc(ShareViewController)
public final class ShareViewController: NSViewController {
    private static let notificationName = Notification.Name("com.beamlink.macos.share")
    private var handled = false

    public override func loadView() {
        self.view = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 64))
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        guard !handled else { return }
        handled = true
        extractAndForwardItems()
    }

    private func extractAndForwardItems() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            finish()
            return
        }

        let group = DispatchGroup()
        let lock = NSLock()
        var filePaths: [String] = []
        var textItems: [String] = []

        for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                        defer { group.leave() }
                        let url: URL? = {
                            if let u = data as? URL { return u }
                            if let d = data as? Data { return URL(dataRepresentation: d, relativeTo: nil) }
                            if let s = data as? String { return URL(string: s) }
                            return nil
                        }()
                        if let path = url?.path, !path.isEmpty {
                            lock.lock()
                            filePaths.append(path)
                            lock.unlock()
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { data, _ in
                        defer { group.leave() }
                        if let url = data as? URL {
                            lock.lock()
                            if url.isFileURL {
                                filePaths.append(url.path)
                            } else {
                                textItems.append(url.absoluteString)
                            }
                            lock.unlock()
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { data, _ in
                        defer { group.leave() }
                        if let text = data as? String, !text.isEmpty {
                            lock.lock()
                            textItems.append(text)
                            lock.unlock()
                        }
                    }
                }
            }
        }

        group.notify(queue: .main) { [weak self] in
            if !filePaths.isEmpty || !textItems.isEmpty {
                var components = URLComponents()
                components.scheme = "beamlink"
                components.host = "share"
                var queryItems: [URLQueryItem] = filePaths.map { URLQueryItem(name: "file", value: $0) }
                if !textItems.isEmpty {
                    queryItems.append(URLQueryItem(name: "text", value: textItems.joined(separator: "\n")))
                }
                components.queryItems = queryItems
                if let url = components.url {
                    NSWorkspace.shared.open(url)
                }
            }
            self?.finish()
        }
    }

    private static func post(_ userInfo: [String: Any]) {
        DistributedNotificationCenter.default().postNotificationName(
            notificationName,
            object: nil,
            userInfo: userInfo,
            deliverImmediately: true
        )
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}

