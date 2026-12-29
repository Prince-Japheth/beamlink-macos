import BeamCore
import BeamPlatform
import SwiftUI

/// Browse files on the paired Android phone and click any file to download it to this Mac.
public struct RemoteFileBrowserView: View {
    @ObservedObject var viewModel: AppViewModel

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    viewModel.navigateRemoteFilesUp()
                } label: {
                    IconsaxIcon("arrow-left-2", size: 14)
                }
                .buttonStyle(.borderless)
                .disabled(viewModel.remoteFilePath.isEmpty)
                .beamTooltip("Go up")

                Text(viewModel.remoteFilePath.isEmpty ? "Android Folders" : viewModel.remoteFilePath)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.head)

                Spacer()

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
            } else if viewModel.remoteFileEntries.isEmpty {
                ContentUnavailableView(
                    "Empty Folder",
                    systemImage: "folder",
                    description: Text("No files found here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(viewModel.remoteFileEntries) { entry in
                    HStack(spacing: 10) {
                        Image(systemName: entry.isDir ? "folder.fill" : "doc.fill")
                            .foregroundStyle(entry.isDir ? Color.accentColor : Color.secondary)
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
                        if entry.isDir {
                            viewModel.browseRemoteFiles(path: entry.path)
                        } else {
                            viewModel.downloadRemoteFile(entry)
                        }
                    }
                }
            }
        }
        .onAppear {
            if viewModel.remoteFileEntries.isEmpty && !viewModel.peers.isEmpty {
                viewModel.browseRemoteFiles(path: "")
            }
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
