import AppKit
import SwiftUI

/// Single reusable non-activating floating tooltip panel that can never be clipped
/// by SwiftUI ScrollViews, Liquid Glass containers, or window edges.
@MainActor
private final class BeamTooltipPanelController {
    static let shared = BeamTooltipPanelController()

    private var panel: NSPanel?
    private var showTask: Task<Void, Never>?

    func scheduleShow(text: String, edge: Edge) {
        showTask?.cancel()
        showTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self.show(text: text, edge: edge)
        }
    }

    func hide() {
        showTask?.cancel()
        showTask = nil
        panel?.orderOut(nil)
    }

    private func show(text: String, edge: Edge) {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.sizeToFit()

        let padX: CGFloat = 10
        let padY: CGFloat = 5
        let size = NSSize(width: ceil(label.frame.width) + padX * 2, height: ceil(label.frame.height) + padY * 2)

        let p: NSPanel
        if let existing = panel {
            p = existing
        } else {
            let created = NSPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.ignoresMouseEvents = true
            created.level = .screenSaver
            created.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
            panel = created
            p = created
        }

        let container = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        container.material = .popover
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = 6
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.75
        container.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.16).cgColor

        label.frame = NSRect(
            x: padX,
            y: (size.height - label.frame.height) / 2,
            width: label.frame.width,
            height: label.frame.height
        )
        container.addSubview(label)
        p.contentView = container

        // Position cleanly relative to the hovered mouse location, clamped inside the visible screen.
        let mouse = NSEvent.mouseLocation
        var originX = mouse.x - size.width / 2
        var originY = edge == .bottom ? (mouse.y - size.height - 16) : (mouse.y + 18)

        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            let vf = screen.visibleFrame
            originX = max(vf.minX + 6, min(originX, vf.maxX - size.width - 6))
            originY = max(vf.minY + 6, min(originY, vf.maxY - size.height - 6))
        }

        p.setFrame(NSRect(x: originX, y: originY, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
    }
}

/// Reliable unclipped hover tooltip that works inside borderless `LSUIElement` / `.statusBar` NSPanels.
public struct BeamTooltipModifier: ViewModifier {
    let text: String
    let edge: Edge

    public func body(content: Content) -> some View {
        content
            .onHover { hovering in
                if hovering {
                    BeamTooltipPanelController.shared.scheduleShow(text: text, edge: edge)
                } else {
                    BeamTooltipPanelController.shared.hide()
                }
            }
            .onDisappear {
                BeamTooltipPanelController.shared.hide()
            }
    }
}

public extension View {
    /// Displays an unclipped floating tooltip on hover inside borderless macOS popovers and windows.
    func beamTooltip(_ text: String, edge: Edge = .top) -> some View {
        modifier(BeamTooltipModifier(text: text, edge: edge))
    }
}
