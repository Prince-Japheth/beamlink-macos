import BeamCore
import BeamPlatform
import SwiftUI

/// Browse files on the paired Android phone with clickable breadcrumbs, instant indexed search,
/// List vs Thumbnail Grid view toggle, and tap-to-download/preview.
public struct RemoteFileBrowserView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var searchQuery = ""
    @State private var isGridView = false
    @State private var previewEntry: RemoteFileEntry?

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    private var filteredEntries: [RemoteFileEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return viewModel.remoteFileEntries }
        // Fast prefix-first ranking then substring match
        let tokens = q.split(separator: " ").map(String.init)
        return viewModel.remoteFileEntries
            .filter { entry in
                let name = entry.name.lowercased()
                return tokens.allSatisfy { name.contains($0) }
            }
            .sorted { a, b in
                let aPrefix = a.name.lowercased().hasPrefix(q)
                let bPrefix = b.name.lowercased().hasPrefix(q)
                if aPrefix != bPrefix { return aPrefix && !bPrefix }
                if a.isDir != b.isDir { return a.isDir && !b.isDir }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    private var breadcrumbs: [(label: String, path: String)] {
        var crumbs: [(String, String)] = [("Android Folders", "")]
        let clean = viewModel.remoteFilePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !clean.isEmpty else { return crumbs }
        let parts = clean.split(separator: "/").map(String.init)
        let prefixCount = (parts.count >= 3 && parts[0] == "storage" && parts[1] == "emulated") ? 3 : 0
        var acc = prefixCount > 0 ? "/" + parts.prefix(prefixCount).joined(separator: "/") : ""
        for idx in prefixCount..<parts.count {
            acc += "/\(parts[idx])"
            crumbs.append((parts[idx], acc))
        }
        return crumbs
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header with back, clickable breadcrumbs, view toggle & refresh
            HStack(spacing: 8) {
                Button {
                    viewModel.navigateRemoteFilesUp()
                } label: {
                    IconsaxIcon("arrow-left-2", size: 14)
                }
                .buttonStyle(.borderless)
                .disabled(viewModel.remoteFilePath.isEmpty)
                .beamTooltip("Go up")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                            if idx > 0 {
                                Text("›")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            let isLast = idx == breadcrumbs.count - 1
                            Button {
                                if !isLast {
                                    viewModel.browseRemoteFiles(path: crumb.path)
                                }
                            } label: {
                                Text(crumb.label)
                                    .font(.caption.weight(isLast ? .semibold : .medium))
                                    .foregroundStyle(isLast ? Color.accentColor : Color.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(isLast ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(isLast)
                        }
                    }
                }

                Button {
                    isGridView.toggle()
                } label: {
                    Image(systemName: isGridView ? "list.bullet" : "square.grid.2x2")
                        .font(.system(size: 13))
                }
                .buttonStyle(.borderless)
                .beamTooltip(isGridView ? "List view" : "Grid view")

                Button {
                    viewModel.browseRemoteFiles(path: viewModel.remoteFilePath)
                } label: {
                    IconsaxIcon("refresh", size: 14)
                }
                .buttonStyle(.borderless)
                .beamTooltip("Refresh")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            // Instant search bar
            if !viewModel.remoteFileEntries.isEmpty || !searchQuery.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Search this folder...", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.callout)
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }

            Divider()

            if viewModel.peers.isEmpty {
                ContentUnavailableView(
                    "Phone Offline",
                    systemImage: "iphone.slash",
                    description: Text("Connect your Android phone to browse its files.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.isLoadingRemoteFiles {
                Spacer()
                ProgressView("Loading Android files...")
                Spacer()
            } else if let err = viewModel.remoteFileError {
                if Self.isPermissionError(err) {
                    let folder = Self.folderName(from: err, fallbackPath: viewModel.remoteFilePath)
                    ContentUnavailableView {
                        Label("Permission Required", systemImage: "lock.fill")
                    } description: {
                        Text("Allow File Access for “\(folder)” in BeamLink on your Android phone (Finish Setup › Allow File Access), then click Request Permission.")
                    } actions: {
                        Button("Request Permission") {
                            viewModel.browseRemoteFiles(path: viewModel.remoteFilePath)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView {
                        Label("Couldn't Open Folder", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(err)
                    } actions: {
                        Button("Retry") {
                            viewModel.browseRemoteFiles(path: viewModel.remoteFilePath)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if filteredEntries.isEmpty {
                ContentUnavailableView(
                    searchQuery.isEmpty ? "Empty Folder" : "No Matches",
                    systemImage: searchQuery.isEmpty ? "folder" : "magnifyingglass",
                    description: Text(searchQuery.isEmpty ? "No files found here." : "No items match “\(searchQuery)”.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if isGridView {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 110, maximum: 140), spacing: 10)],
                        spacing: 12
                    ) {
                        ForEach(filteredEntries) { entry in
                            VStack(spacing: 6) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color.primary.opacity(0.05))
                                        .frame(height: 76)
                                    Image(systemName: Self.symbolName(for: entry))
                                        .font(.system(size: 28))
                                        .foregroundStyle(entry.isDir ? Color.accentColor : Self.iconTint(for: entry))
                                }
                                Text(entry.name)
                                    .font(.caption)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                if !entry.isDir {
                                    Text(ByteCountFormatter.string(fromByteCount: entry.sizeBytes, countStyle: .file))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(6)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                handleTap(entry)
                            }
                        }
                    }
                    .padding(12)
                }
            } else {
                List(filteredEntries) { entry in
                    HStack(spacing: 10) {
                        Image(systemName: Self.symbolName(for: entry))
                            .foregroundStyle(entry.isDir ? Color.accentColor : Self.iconTint(for: entry))
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.name)
                                .font(.body)
                                .lineLimit(1)
                            if !entry.isDir {
                                Text(ByteCountFormatter.string(fromByteCount: entry.sizeBytes, countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if entry.isDir {
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        } else {
                            Button("Download") {
                                viewModel.downloadRemoteFile(entry)
                            }
                            .controlSize(.small)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        handleTap(entry)
                    }
                }
            }
        }
        .onAppear {
            if viewModel.remoteFileEntries.isEmpty && !viewModel.peers.isEmpty {
                viewModel.browseRemoteFiles(path: "")
            }
        }
        .onChange(of: viewModel.remoteFilePath) { _, _ in
            searchQuery = ""
        }
    }

    private func handleTap(_ entry: RemoteFileEntry) {
        if entry.isDir {
            viewModel.browseRemoteFiles(path: entry.path)
        } else {
            viewModel.downloadRemoteFile(entry)
        }
    }

    private static func symbolName(for entry: RemoteFileEntry) -> String {
        if entry.isDir { return "folder.fill" }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "gif", "webp", "heic": return "photo.fill"
        case "mp4", "mov", "mkv", "avi", "webm": return "film.fill"
        case "mp3", "m4a", "wav", "flac", "ogg": return "waveform"
        case "pdf": return "doc.richtext.fill"
        case "zip", "tar", "gz", "rar", "7z": return "doc.zipper"
        case "swift", "kt", "ts", "js", "py", "json", "md", "txt": return "doc.text.fill"
        default: return "doc.fill"
        }
    }

    private static func iconTint(for entry: RemoteFileEntry) -> Color {
        let ext = (entry.name as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "gif", "webp", "heic": return .pink
        case "mp4", "mov", "mkv", "avi", "webm": return .purple
        case "mp3", "m4a", "wav", "flac", "ogg": return .orange
        case "pdf": return .red
        default: return .secondary
        }
    }

    private static func isPermissionError(_ message: String) -> Bool {
        let lower = message.lowercased()
        return message.hasPrefix("__PERMISSION_DENIED__:")
            || message.hasPrefix("__PERMISSION_PROMPT__:")
            || lower.contains("don't have permission")
            || lower.contains("don’t have permission")
            || lower.contains("no permission")
            || lower.contains("permission denied")
            || lower.contains("operation not permitted")
            || lower.contains("access denied")
    }

    private static func folderName(from message: String, fallbackPath: String) -> String {
        if message.hasPrefix("__PERMISSION_DENIED__:") || message.hasPrefix("__PERMISSION_PROMPT__:") {
            let name = message.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
            if !name.isEmpty { return name }
        }
        let last = URL(fileURLWithPath: fallbackPath).lastPathComponent
        return last.isEmpty ? "folder" : last
    }
}
