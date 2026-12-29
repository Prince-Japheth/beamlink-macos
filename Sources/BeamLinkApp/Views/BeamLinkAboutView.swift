import AppKit
import SwiftUI

struct BeamLinkAboutView: View {
    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        return "Version \(short)"
    }

    var body: some View {
        ZStack {
            AboutGlassBackground(cornerRadius: 24)
                .ignoresSafeArea()
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.75)
                        .ignoresSafeArea()
                )

            VStack(spacing: 12) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 68, height: 68)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.white.opacity(0.12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(Color.white.opacity(0.24), lineWidth: 0.75)
                            )
                            .frame(width: 68, height: 68)
                        Image(systemName: "laptopcomputer.and.iphone")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }

                Text("BeamLink")
                    .font(.title2.weight(.bold))

                Text(appVersion)
                    .font(.callout)
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    Link("GitHub", destination: URL(string: "https://github.com/Prince-Japheth/beamlink-macos")!)
                    Text("|").foregroundStyle(.tertiary)
                    Link("Android", destination: URL(string: "https://github.com/Prince-Japheth/beamlink-android")!)
                    Text("|").foregroundStyle(.tertiary)
                    Link("BeamClip", destination: URL(string: "https://github.com/Prince-Japheth/beamclip")!)
                }
                .font(.caption)

                Text("Encrypted Mac ↔ Android bridge.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)

                Text("Copyright © Prince Japheth")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 34)
            .padding(.bottom, 22)
        }
        .frame(width: 290, height: 275)
        .ignoresSafeArea()
    }
}

private struct AboutGlassBackground: NSViewRepresentable {
    var cornerRadius: CGFloat = 24
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        v.alphaValue = 1.0
        v.wantsLayer = true
        v.layer?.cornerRadius = cornerRadius
        v.layer?.cornerCurve = .continuous
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .popover
        nsView.blendingMode = .behindWindow
        nsView.state = .active
        nsView.alphaValue = 1.0
        nsView.layer?.cornerRadius = cornerRadius
        nsView.layer?.cornerCurve = .continuous
    }
}

