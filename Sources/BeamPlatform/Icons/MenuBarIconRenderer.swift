import AppKit
import BeamCore

/// Renders a crisp, monochrome template NSImage (18x18 pt) for the macOS menu bar.
/// Depicts a laptop and smartphone bridged by a subtle wireless link arc — never a checkmark circle.
public enum MenuBarIconRenderer {
    public static func render(state: ConnectionState, hasPeers: Bool) -> NSImage {
        let size = NSSize(width: 22, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()

            let lineWidth: CGFloat = 1.35

            // 1. Laptop screen (left)
            let screenRect = NSRect(x: 1.5, y: 5.5, width: 10.5, height: 7.5)
            let screenPath = NSBezierPath(roundedRect: screenRect, xRadius: 1.3, yRadius: 1.3)
            screenPath.lineWidth = lineWidth
            screenPath.stroke()

            // Laptop base
            let basePath = NSBezierPath()
            basePath.move(to: NSPoint(x: 0.4, y: 4.0))
            basePath.line(to: NSPoint(x: 13.1, y: 4.0))
            basePath.lineWidth = lineWidth + 0.25
            basePath.lineCapStyle = .round
            basePath.stroke()

            // 2. Smartphone (right)
            let phoneRect = NSRect(x: 14.8, y: 3.3, width: 5.7, height: 10.8)
            let phonePath = NSBezierPath(roundedRect: phoneRect, xRadius: 1.2, yRadius: 1.2)
            phonePath.lineWidth = lineWidth
            phonePath.stroke()

            // Phone home indicator dot
            let homeDot = NSBezierPath(ovalIn: NSRect(x: 17.0, y: 4.4, width: 1.3, height: 1.3))
            homeDot.fill()

            // 3. Bridge status indicator between laptop & phone
            switch state {
            case .connected where hasPeers, .local:
                // Solid dual link arc + active peer dot inside laptop screen
                let arc = NSBezierPath()
                arc.move(to: NSPoint(x: 11.4, y: 14.0))
                arc.curve(
                    to: NSPoint(x: 15.8, y: 14.4),
                    controlPoint1: NSPoint(x: 12.6, y: 16.5),
                    controlPoint2: NSPoint(x: 14.6, y: 16.5)
                )
                arc.lineWidth = 1.3
                arc.lineCapStyle = .round
                arc.stroke()

                let activeDot = NSBezierPath(ovalIn: NSRect(x: 5.2, y: 7.7, width: 3.1, height: 3.1))
                activeDot.fill()

            case .connected:
                // Connected to relay, waiting for peer: subtle open arc
                let arc = NSBezierPath()
                arc.move(to: NSPoint(x: 11.6, y: 14.1))
                arc.curve(
                    to: NSPoint(x: 15.6, y: 14.4),
                    controlPoint1: NSPoint(x: 12.8, y: 16.1),
                    controlPoint2: NSPoint(x: 14.4, y: 16.1)
                )
                arc.lineWidth = 1.15
                arc.lineCapStyle = .round
                arc.setLineDash([1.6, 1.5], count: 2, phase: 0)
                arc.stroke()

            case .connecting, .reconnecting:
                // Dashed sync arc
                let arc = NSBezierPath()
                arc.move(to: NSPoint(x: 11.0, y: 13.8))
                arc.curve(
                    to: NSPoint(x: 16.2, y: 14.3),
                    controlPoint1: NSPoint(x: 12.5, y: 16.8),
                    controlPoint2: NSPoint(x: 14.8, y: 16.8)
                )
                arc.lineWidth = 1.25
                arc.lineCapStyle = .round
                arc.setLineDash([1.2, 1.6], count: 2, phase: 0)
                arc.stroke()

            case .unconfigured, .unpaired, .error:
                // Subtle diagonal slash over link gap
                let slash = NSBezierPath()
                slash.move(to: NSPoint(x: 11.5, y: 16.0))
                slash.line(to: NSPoint(x: 16.0, y: 11.5))
                slash.lineWidth = 1.35
                slash.lineCapStyle = .round
                slash.stroke()
            }

            return true
        }
        image.isTemplate = true
        return image
    }
}

