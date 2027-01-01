import AppKit
import BeamClipCore
import BeamClipUI
import BeamPlatform
import SwiftUI

/// Embedded BeamClip history, pins, and Vision OCR manager right inside BeamLink.
/// Shares `~/.config/BeamClip/` with the standalone BeamClip app so both stay in sync.
public struct ClipboardTabView: View {
    @ObservedObject var viewModel: AppViewModel
    @StateObject private var store: ClipboardHistoryStore
    @State private var selectedID: UUID?

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        _store = StateObject(
            wrappedValue: ClipboardHistoryStore(
                appFolderName: "BeamClip",
                monitorPasteboard: false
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
                               let url = store.imageURL(for: item) {
                                ClipThumbnail(url: url, maxPixelSize: 120, cornerRadius: 4)
                                    .frame(width: 44, height: 32)
                            } else {
                                Image(systemName: item.kind == .file ? "doc.fill" : "doc.on.clipboard")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20)
                            }
                            Text(item.displayTitle.clippedForDisplay(300).replacingOccurrences(of: "\n", with: " "))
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
                           let url = store.imageURL(for: item) {
                            ClipThumbnail(url: url, maxPixelSize: 520, cornerRadius: 8)
                                .frame(maxWidth: .infinity, maxHeight: 190)

                            if let ocr = item.ocrText, !ocr.isEmpty {
                                Text("EXTRACTED OCR TEXT")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ScrollView {
                                    Text(ocr.clippedForDisplay(5_000))
                                        .font(.caption)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        } else {
                            ScrollView {
                                Text((item.text ?? item.filePaths.joined(separator: "\n")).clippedForDisplay(5_000))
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

