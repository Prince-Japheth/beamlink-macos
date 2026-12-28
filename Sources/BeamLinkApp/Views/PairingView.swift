import BeamCore
import BeamPlatform
import SwiftUI

public struct PairingView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var pasteCodeInput: String = ""

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Flat connection status banner
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                    .help(statusSummary)
                Text(statusSummary)
                    .font(.subheadline.weight(.medium))
                Spacer()
                if !viewModel.peers.isEmpty {
                    Button {
                        viewModel.sendPing()
                    } label: {
                        HStack(spacing: 4) {
                            IconsaxIcon("notification", size: 13)
                            Text("Ping")
                        }
                    }
                    .controlSize(.small)
                    .help("Ring paired device")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.05))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))

            // Main QR + Key card
            HStack(alignment: .center, spacing: 18) {
                if !viewModel.pairingCode.isEmpty,
                   let qrImage = QRCodeGenerator.generate(from: viewModel.pairingCode, scale: 6) {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 152, height: 152)
                        .padding(10)
                        .background(Color.white)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 172, height: 172)
                        .overlay(
                            Text("Unpaired")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        )
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        IconsaxIcon("shield-tick", size: 16)
                            .help("End-to-end encryption key fingerprint")
                        Text("Fingerprint: \(viewModel.fingerprint)")
                            .font(.headline.monospaced())
                    }

                    Text("Scan this QR code from BeamLink on Android, or copy the code below. Keys stay end-to-end encrypted on your devices.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(viewModel.pairingCode.isEmpty ? "—" : viewModel.pairingCode)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Color.primary.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                    HStack(spacing: 8) {
                        Button("Copy Code") {
                            viewModel.copyPairingCode()
                        }
                        .disabled(viewModel.pairingCode.isEmpty)
                        .help("Copy pairing code to clipboard")

                        Button("Rotate Key") {
                            viewModel.rotatePairingKey()
                        }
                        .help("Generate a new encryption key (requires re-pairing)")

                        Button("Unpair", role: .destructive) {
                            viewModel.unpair()
                        }
                        .help("Remove paired key from this Mac")
                    }
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            // Manual pairing input
            VStack(alignment: .leading, spacing: 6) {
                Text("Or Pair With Android Code")
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 8) {
                    TextField("BL1-...", text: $pasteCodeInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                    Button("Apply") {
                        if viewModel.applyPairingCode(pasteCodeInput) {
                            pasteCodeInput = ""
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(pasteCodeInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Pair using the entered Android code")
                }
            }

            if let feedback = viewModel.lastFeedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(18)
    }

    private var statusSummary: String {
        if let peer = viewModel.peers.first {
            return "Connected to \(peer.name)"
        }
        switch viewModel.connectionState {
        case .connected: return "Connected to relay • Waiting for Android"
        case .local: return "Connected locally • Direct LAN (No Internet)"
        case .connecting, .reconnecting: return viewModel.connectionState.rawValue
        case .unconfigured: return "Supabase not configured"
        case .unpaired: return "Not paired"
        case .error: return "Connection error"
        }
    }

    private var statusColor: Color {
        if !viewModel.peers.isEmpty { return .green }
        switch viewModel.connectionState {
        case .connected: return .orange
        case .local: return .green
        case .connecting, .reconnecting: return .yellow
        case .unconfigured, .unpaired, .error: return .red
        }
    }
}
