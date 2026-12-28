import BeamCore
import SwiftUI

public struct TransferListView: View {
    @ObservedObject var viewModel: AppViewModel

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !viewModel.activeTransfers.isEmpty {
                Text("Active")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(viewModel.activeTransfers) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(item.fileName)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                viewModel.cancelTransfer(item)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                        ProgressView(value: item.progress)
                            .progressViewStyle(.linear)
                    }
                }
            }

            if !viewModel.recentTransfers.isEmpty {
                Text("Recent")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(viewModel.recentTransfers.prefix(5)) { item in
                    HStack(spacing: 6) {
                        Image(systemName: item.direction == .incoming ? "arrow.down.circle" : "arrow.up.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.fileName)
                                .font(.caption)
                                .lineLimit(1)
                            if let preview = item.textPreview {
                                Text(preview)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Button {
                            viewModel.recopyTransfer(item)
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .help("Copy again")
                        if let path = item.localFilePath {
                            Button {
                                viewModel.revealInFinder(path)
                            } label: {
                                Image(systemName: "folder")
                            }
                            .buttonStyle(.borderless)
                            .help("Reveal in Finder")
                        }
                    }
                }
            }
        }
    }
}

