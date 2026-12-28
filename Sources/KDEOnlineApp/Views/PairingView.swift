import KDEPlatform
import SwiftUI

public struct PairingView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var pasteCodeInput: String = ""

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Scan this QR code from KDE Online on your Android phone, or paste a pairing code generated on your phone. Both devices derive the exact same AES-256-GCM encryption keys locally — Supabase never sees plaintext or stores your data.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                HStack(alignment: .top, spacing: 20) {
                    if !viewModel.pairingCode.isEmpty,
                       let qrImage = QRCodeGenerator.generate(from: viewModel.pairingCode, scale: 6) {
                        Image(nsImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 176, height: 176)
                            .padding(8)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    } else {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.secondary.opacity(0.15))
                            .frame(width: 192, height: 192)
                            .overlay(Text("Unpaired").foregroundStyle(.secondary))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Label("Fingerprint: \(viewModel.fingerprint)", systemImage: "lock.shield")
                            .font(.headline.monospaced())

                        Text("Pairing Code")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(viewModel.pairingCode.isEmpty ? "—" : viewModel.pairingCode)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(3)

                        HStack {
                            Button("Copy Code") {
                                viewModel.copyPairingCode()
                            }
                            .disabled(viewModel.pairingCode.isEmpty)

                            Button("Rotate Key") {
                                viewModel.rotatePairingKey()
                            }
                        }

                        Button("Unpair", role: .destructive) {
                            viewModel.unpair()
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("Or Pair With Android Code")
                        .font(.subheadline.weight(.semibold))
                    HStack {
                        TextField("KDE1-...", text: $pasteCodeInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                        Button("Apply") {
                            if viewModel.applyPairingCode(pasteCodeInput) {
                                pasteCodeInput = ""
                            }
                        }
                        .disabled(pasteCodeInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                if let feedback = viewModel.lastFeedback {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
    }
}

