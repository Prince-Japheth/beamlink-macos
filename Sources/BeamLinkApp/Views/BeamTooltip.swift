import SwiftUI

/// Reliable flat hover tooltip that works inside borderless `LSUIElement` / `.statusBar` NSPanels
/// where AppKit's native `.help(...)` tooltip rects are delayed or suppressed.
public struct BeamTooltipModifier: ViewModifier {
    let text: String
    let edge: Edge
    @State private var isHovered = false
    @State private var showTip = false
    @State private var hoverTask: Task<Void, Never>?

    public func body(content: Content) -> some View {
        content
            .help(text)
            .onHover { hovering in
                isHovered = hovering
                hoverTask?.cancel()
                if hovering {
                    hoverTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        if !Task.isCancelled && isHovered {
                            showTip = true
                        }
                    }
                } else {
                    showTip = false
                }
            }
            .overlay(alignment: edge == .bottom ? .bottom : .top) {
                if showTip {
                    Text(text)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(.regularMaterial)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Color.primary.opacity(0.16), lineWidth: 0.75)
                        )
                        .offset(y: edge == .bottom ? 26 : -26)
                        .allowsHitTesting(false)
                        .zIndex(999)
                }
            }
    }
}

public extension View {
    /// Displays an instant flat tooltip on hover inside borderless macOS popovers and windows.
    func beamTooltip(_ text: String, edge: Edge = .top) -> some View {
        modifier(BeamTooltipModifier(text: text, edge: edge))
    }
}
