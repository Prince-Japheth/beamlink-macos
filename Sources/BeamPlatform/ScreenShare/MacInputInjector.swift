import AppKit
import ApplicationServices
import BeamCore
import CoreGraphics
import Foundation
import os

/// Injects normalized remote mouse/touch and keyboard events into macOS using CGEvent.
public enum MacInputInjector {
    private static let logger = Logger(subsystem: "com.beamlink.macos", category: "InputInjector")
    private static let displayLock = NSLock()
    private nonisolated(unsafe) static var _activeDisplayID: CGDirectDisplayID?
    /// When BeamLink streams a virtual portrait display, touch coordinates map to that display's bounds.
    public static var activeDisplayID: CGDirectDisplayID? {
        get {
            displayLock.lock()
            defer { displayLock.unlock() }
            return _activeDisplayID
        }
        set {
            displayLock.lock()
            _activeDisplayID = newValue
            displayLock.unlock()
        }
    }

    public static func ensureAccessibilityPermission(prompt: Bool = false) -> Bool {
        if prompt {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    public static func handle(_ event: RemoteControlEvent) {
        guard ensureAccessibilityPermission(prompt: false) else {
            logger.warning("Dropping remote control event '\(event.kind, privacy: .public)': Accessibility permission not granted.")
            return
        }
        let bounds = CGDisplayBounds(activeDisplayID ?? CGMainDisplayID())
        let px = bounds.origin.x + clamp01(event.x) * bounds.width
        let py = bounds.origin.y + clamp01(event.y) * bounds.height
        let point = CGPoint(x: px, y: py)

        switch event.kind {
        case "tap":
            postMouse(.mouseMoved, at: point, button: .left)
            postMouse(.leftMouseDown, at: point, button: .left)
            postMouse(.leftMouseUp, at: point, button: .left)
        case "cursor":
            postMouse(.mouseMoved, at: point, button: .left)
        case "cursor_delta":
            let cur = currentMousePoint()
            let next = CGPoint(
                x: max(bounds.minX, min(bounds.maxX - 1, cur.x + event.dx)),
                y: max(bounds.minY, min(bounds.maxY - 1, cur.y + event.dy))
            )
            postMouse(.mouseMoved, at: next, button: .left)
        case "left_click":
            let cur = currentMousePoint()
            postMouse(.leftMouseDown, at: cur, button: .left)
            postMouse(.leftMouseUp, at: cur, button: .left)
        case "double_click":
            let cur = currentMousePoint()
            if let d1 = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: cur, mouseButton: .left),
               let u1 = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: cur, mouseButton: .left),
               let d2 = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: cur, mouseButton: .left),
               let u2 = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: cur, mouseButton: .left) {
                d1.setIntegerValueField(.mouseEventClickState, value: 1)
                u1.setIntegerValueField(.mouseEventClickState, value: 1)
                d2.setIntegerValueField(.mouseEventClickState, value: 2)
                u2.setIntegerValueField(.mouseEventClickState, value: 2)
                d1.post(tap: .cghidEventTap)
                u1.post(tap: .cghidEventTap)
                d2.post(tap: .cghidEventTap)
                u2.post(tap: .cghidEventTap)
            }
        case "right_click_here":
            let cur = currentMousePoint()
            postMouse(.rightMouseDown, at: cur, button: .right)
            postMouse(.rightMouseUp, at: cur, button: .right)
        case "down_here":
            postMouse(.leftMouseDown, at: currentMousePoint(), button: .left)
        case "up_here":
            postMouse(.leftMouseUp, at: currentMousePoint(), button: .left)
        case "drag_delta":
            let cur = currentMousePoint()
            let next = CGPoint(
                x: max(bounds.minX, min(bounds.maxX - 1, cur.x + event.dx)),
                y: max(bounds.minY, min(bounds.maxY - 1, cur.y + event.dy))
            )
            postMouse(.leftMouseDragged, at: next, button: .left)
        case "right_click":
            postMouse(.mouseMoved, at: point, button: .right)
            postMouse(.rightMouseDown, at: point, button: .right)
            postMouse(.rightMouseUp, at: point, button: .right)
        case "down":
            postMouse(.mouseMoved, at: point, button: .left)
            postMouse(.leftMouseDown, at: point, button: .left)
        case "move":
            postMouse(.leftMouseDragged, at: point, button: .left)
        case "up":
            postMouse(.leftMouseUp, at: point, button: .left)
        case "media":
            guard let action = event.key?.lowercased() else { return }
            postMediaKey(action)
        case "three_finger_swipe":
            guard let dir = event.key?.lowercased() else { return }
            let code: CGKeyCode?
            switch dir {
            case "left":  code = 124 // Ctrl + Right Arrow (next Space, natural swipe left)
            case "right": code = 123 // Ctrl + Left Arrow (previous Space, natural swipe right)
            case "up":    code = 126 // Ctrl + Up Arrow (Mission Control)
            case "down":  code = 125 // Ctrl + Down Arrow (App Exposé)
            default:      code = nil
            }
            if let code,
               let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
               let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) {
                down.flags = .maskControl
                up.flags = .maskControl
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
                logger.info("Injected three_finger_swipe '\(dir, privacy: .public)'")
            }
        case "scroll":
            let rawY = event.dy * 18.0
            let rawX = event.dx * 18.0
            let wheelY = Int32(rawY.rounded())
            let wheelX = Int32(rawX.rounded())
            let finalY: Int32 = wheelY != 0 ? wheelY : (event.dy > 0 ? 1 : (event.dy < 0 ? -1 : 0))
            let finalX: Int32 = wheelX != 0 ? wheelX : (event.dx > 0 ? 1 : (event.dx < 0 ? -1 : 0))
            guard finalY != 0 || finalX != 0 else { return }
            if let scroll = CGEvent(
                scrollWheelEvent2Source: nil,
                units: .pixel,
                wheelCount: 2,
                wheel1: finalY,
                wheel2: finalX,
                wheel3: 0
            ) {
                scroll.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                scroll.post(tap: .cghidEventTap)
                logger.info("Injected scroll wheelY=\(finalY, privacy: .public) wheelX=\(finalX, privacy: .public)")
            }
        case "text":
            guard let text = event.text, !text.isEmpty else { return }
            let chars = Array(text.utf16)
            if let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
               let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) {
                down.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: chars)
                up.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: chars)
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
        case "key":
            guard let keyName = event.key?.lowercased(),
                  let code = keyCode(for: keyName) else { return }
            if let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
               let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) {
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
        default:
            break
        }
    }

    private static func currentMousePoint() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    private static func postMediaKey(_ action: String) {
        let keyType: Int32?
        switch action {
        case "play_pause": keyType = 16 // NX_KEYTYPE_PLAY
        case "next": keyType = 17       // NX_KEYTYPE_NEXT
        case "previous": keyType = 18   // NX_KEYTYPE_PREVIOUS
        case "volume_up": keyType = 0   // NX_KEYTYPE_SOUND_UP
        case "volume_down": keyType = 1 // NX_KEYTYPE_SOUND_DOWN
        case "mute": keyType = 7        // NX_KEYTYPE_MUTE
        default: keyType = nil
        }
        guard let key = keyType else { return }
        func send(_ down: Bool) {
            let flags = down ? 0x0a00 : 0x0b00
            let data1 = Int((key << 16) | Int32(flags))
            guard let ev = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags)),
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ) else { return }
            ev.cgEvent?.post(tap: .cghidEventTap)
        }
        send(true)
        send(false)
        logger.info("Injected media key: \(action, privacy: .public)")
    }

    private static func postMouse(_ type: CGEventType, at point: CGPoint, button: CGMouseButton) {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button)?
            .post(tap: .cghidEventTap)
    }

    private static func clamp01(_ v: Double) -> Double {
        max(0.0, min(1.0, v))
    }

    /// Returns true if the currently focused UI element on macOS accepts text input
    /// (native text fields/areas or editable web inputs via AX settable value).
    public static func isFocusedElementTextInput() -> Bool {
        guard ensureAccessibilityPermission(prompt: false) else { return false }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        var status = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        if status != .success || focusedRef == nil {
            if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
                let appEl = AXUIElementCreateApplication(pid)
                status = AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focusedRef)
            }
        }
        guard status == .success, let focused = focusedRef else { return false }
        let element = focused as! AXUIElement

        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = (roleRef as? String) ?? ""

        let textRoles: Set<String> = [
            "AXTextField",
            "AXTextArea",
            "AXComboBox",
            "AXSearchField",
            "AXSecureTextField"
        ]
        if textRoles.contains(role) {
            return true
        }

        var subroleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef)
        let subrole = (subroleRef as? String) ?? ""
        if subrole == "AXSecureTextField" || subrole == "AXSearchField" {
            return true
        }

        // Web contentEditable / inputs sometimes report non-standard roles with a settable AXValue
        let nonTextRoles: Set<String> = [
            "AXSlider", "AXScrollBar", "AXCheckBox", "AXRadioButton",
            "AXPopUpButton", "AXMenuButton", "AXSplitter", "AXDisclosureTriangle",
            "AXWindow", "AXApplication", "AXGroup", "AXScrollArea", "AXWebArea"
        ]
        if !nonTextRoles.contains(role) {
            var settable: DarwinBoolean = false
            if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success,
               settable.boolValue {
                return true
            }
        }
        return false
    }

    private static func keyCode(for name: String) -> CGKeyCode? {
        switch name {
        case "return", "enter": return 36
        case "backspace", "delete": return 51
        case "tab": return 48
        case "space": return 49
        case "escape", "esc": return 53
        case "left": return 123
        case "right": return 124
        case "down": return 125
        case "up": return 126
        default: return nil
        }
    }
}

