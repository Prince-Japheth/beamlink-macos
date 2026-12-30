import AppKit
import BeamClipCore
import BeamPlatform
import ImageIO
import SwiftUI

@MainActor
private enum EmbeddedClipImageCache {
    static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 60
        return c
    }()

    static func image(for url: URL, maxPixelSize: CGFloat) -> NSImage? {
        let key = "\(url.path)|\(Int(maxPixelSize))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return NSImage(contentsOf: url)
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
            let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            cache.setObject(img, forKey: key)
            return img
        }
        return NSImage(contentsOf: url)
    }
}

/// Embedded BeamClip history, pins, and Vision OCR manager right inside BeamLink.
/// Shares `~/.config/BeamClip/` with the standalone BeamClip app so both stay in sync.
public struct ClipboardTabView: View {
    @ObservedObject var viewModel: AppViewModel
    @StateObject private var store: ClipboardHistoryStore
    @State private var selectedID: UUID?

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        let standaloneRunning = !NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.beamlink.beamclip")
            .isEmpty
        _store = StateObject(
            wrappedValue: ClipboardHistoryStore(
                appFolderName: "BeamClip",
                monitorPasteboard: !standaloneRunning
            )
        )
    }

    private var visibleItems: [ClipItem] {
        store.filteredItems
    }

    private var selectedItem: ClipItem? {
        if let id = selectedID, let found = visibleItems.first(where: { $0.id == id }) {
            return found
        }
        return visibleItems.first
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Search & toolbar
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search clipboard & image OCR text...", text: $store.searchQuery)
                    .textFieldStyle(.roundedBorder)
                if !store.searchQuery.isEmpty {
                    Button {
                        store.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    store.reloadFromDisk()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Reload clipboard history")
                Button("Clear") {
                    store.clearUnpinned()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(10)

            Divider()

            HStack(spacing: 0) {
                if visibleItems.isEmpty {
                    ContentUnavailableView(
                        store.searchQuery.isEmpty ? "Clipboard Empty" : "No Matches",
                        systemImage: store.searchQuery.isEmpty ? "doc.on.clipboard" : "magnifyingglass",
                        description: Text(store.searchQuery.isEmpty ? "Copy text, files, or screenshots." : "No match for “\(store.searchQuery)”.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(visibleItems, selection: $selectedID) { item in
                        HStack(spacing: 8) {
                            if item.kind == .image,
                               let url = store.imageURL(for: item),
                               let img = EmbeddedClipImageCache.image(for: url, maxPixelSize: 120) {
                                Image(nsImage: img)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 44, height: 32)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            } else {
                                Image(systemName: item.kind == .file ? "doc.fill" : "doc.on.clipboard")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20)
                            }
                            Text(item.displayTitle.replacingOccurrences(of: "\n", with: " "))
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Button {
                                store.togglePin(item)
                            } label: {
                                Image(systemName: item.isPinned ? "pin.fill" : "pin")
                                    .font(.caption2)
                                    .foregroundStyle(item.isPinned ? Color.accentColor : Color.secondary.opacity(0.6))
                            }
                            .buttonStyle(.plain)
                            .help(item.isPinned ? "Unpin" : "Pin")
                        }
                        .tag(item.id)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedID = item.id
                        }
                        .contextMenu {
                            Button("Copy to Mac") { store.copyItem(item) }
                            Button("Send to Phone") { sendItemToPhone(item) }
                            if item.kind == .image {
                                Button("Copy OCR Text") { store.copyAndPasteOCRText(of: item, pasteAfter: false) }
                            }
                            Button(item.isPinned ? "Unpin" : "Pin") { store.togglePin(item) }
                            Divider()
                            Button("Delete", role: .destructive) { store.delete(item) }
                        }
                    }
                    .listStyle(.inset)
                    .frame(minWidth: 250, maxWidth: .infinity, maxHeight: .infinity)
                }

                Divider()

                // Right preview + actions pane
                if let item = selectedItem {
                    VStack(alignment: .leading, spacing: 10) {
                        if item.kind == .image,
                           let url = store.imageURL(for: item),
                           let img = EmbeddedClipImageCache.image(for: url, maxPixelSize: 520) {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity, maxHeight: 190)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                            if let ocr = item.ocrText, !ocr.isEmpty {
                                Text("EXTRACTED OCR TEXT")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ScrollView {
                                    Text(ocr)
                                        .font(.caption)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        } else {
                            ScrollView {
                                Text(item.text ?? item.filePaths.joined(separator: "\n"))
                                    .font(.caption)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }

                        Spacer()

                        if let hint = store.statusHint {
                            Text(hint)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                        }

                        HStack(spacing: 6) {
                            Button("Copy") {
                                store.copyItem(item)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("Send to Phone") {
                                sendItemToPhone(item)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            if item.kind == .image {
                                Button("OCR") {
                                    store.copyAndPasteOCRText(of: item, pasteAfter: false)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(12)
                    .frame(width: 245)
                }
            }
        }
        .onAppear {
            store.reloadFromDisk()
            if selectedID == nil {
                selectedID = store.mostRecentItemID ?? visibleItems.first?.id
            }
        }
    }

    private func sendItemToPhone(_ item: ClipItem) {
        store.copyItem(item)
        viewModel.sendClipboardNow()
    }
}

