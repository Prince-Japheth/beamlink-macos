import BeamCore
import BeamPlatform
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
                                IconsaxIcon("close-circle", size: 14)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .beamTooltip("Cancel transfer")
                        }
                        ProgressView(value: item.progress)
                            .progressViewStyle(.linear)
                    }
                }
            }

            if !viewModel.recentTransfers.isEmpty {
                HStack {
                    Text("Recent")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") {
                        viewModel.clearRecentTransfers()
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Clear recent transfer history")
                }
                ForEach(viewModel.recentTransfers.prefix(5)) { item in
                    HStack(spacing: 6) {
                        IconsaxIcon(item.direction == .incoming ? "received" : "send", size: 13)
                            .foregroundStyle(.secondary)
                            .help(item.direction == .incoming ? "Received" : "Sent")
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
                            IconsaxIcon("copy", size: 13)
                        }
                        .buttonStyle(.borderless)
                        .beamTooltip("Copy again")
                        if let path = item.localFilePath {
                            Button {
                                viewModel.revealInFinder(path)
                            } label: {
                                IconsaxIcon("folder-open", size: 13)
                            }
                            .buttonStyle(.borderless)
                            .beamTooltip("Reveal in Finder")
                        }
                    }
                }
            }
        }
    }
}

