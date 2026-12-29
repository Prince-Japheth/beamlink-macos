import CoreGraphics
import Foundation
import os

/// Creates a temporary virtual display via CoreGraphics runtime APIs (`CGVirtualDisplay`)
/// so Android portrait screen-sharing renders a native phone-aspect macOS desktop with zero black bars.
public final class VirtualPortraitDisplay: @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.beamlink.macos", category: "VirtualPortraitDisplay")

    private var displayObject: AnyObject?
    public private(set) var displayID: CGDirectDisplayID = 0
    public private(set) var width: Int = 0
    public private(set) var height: Int = 0

    public init() {}

    @discardableResult
    public func create(width: Int, height: Int) -> CGDirectDisplayID? {
        destroy()

        let w = max(480, min(1080, width)) & ~1
        let h = max(800, min(1920, height)) & ~1

        guard let descClass = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
              let modeClass = NSClassFromString("CGVirtualDisplayMode") as? NSObject.Type,
              let settingsClass = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
              let displayClass = NSClassFromString("CGVirtualDisplay") as? NSObject.Type else {
            Self.logger.error("CGVirtualDisplay classes unavailable on this macOS version.")
            return nil
        }

        let desc = descClass.init()
        desc.setValue("BeamLink Phone Display", forKey: "name")
        desc.setValue(NSNumber(value: w), forKey: "maxPixelsWide")
        desc.setValue(NSNumber(value: h), forKey: "maxPixelsHigh")
        desc.setValue(NSValue(size: NSSize(width: Double(w) / 10.0, height: Double(h) / 10.0)), forKey: "sizeInMillimeters")
        desc.setValue(NSNumber(value: 0xBEEF), forKey: "vendorID")
        desc.setValue(NSNumber(value: 0x0002), forKey: "productID")
        desc.setValue(NSNumber(value: 0x0001), forKey: "serialNum")
        desc.setValue(DispatchQueue.main, forKey: "queue")

        typealias ModeInit = @convention(c) (AnyObject, Selector, UInt32, UInt32, Double) -> AnyObject?
        let modeSel = NSSelectorFromString("initWithWidth:height:refreshRate:")
        let modeAlloc = modeClass.perform(NSSelectorFromString("alloc")).takeUnretainedValue()
        let modeImp = unsafeBitCast(modeAlloc.method(for: modeSel), to: ModeInit.self)
        guard let mode = modeImp(modeAlloc, modeSel, UInt32(w), UInt32(h), 60.0) else {
            Self.logger.error("Failed to create CGVirtualDisplayMode.")
            return nil
        }

        let settings = settingsClass.init()
        settings.setValue(NSNumber(value: 0), forKey: "hiDPI")
        settings.setValue([mode], forKey: "modes")

        typealias DispInit = @convention(c) (AnyObject, Selector, AnyObject) -> AnyObject?
        let dispSel = NSSelectorFromString("initWithDescriptor:")
        let dispAlloc = displayClass.perform(NSSelectorFromString("alloc")).takeUnretainedValue()
        let dispImp = unsafeBitCast(dispAlloc.method(for: dispSel), to: DispInit.self)
        guard let disp = dispImp(dispAlloc, dispSel, desc) else {
            Self.logger.error("Failed to create CGVirtualDisplay.")
            return nil
        }

        let applySel = NSSelectorFromString("applySettings:")
        _ = disp.perform(applySel, with: settings)

        let id = (disp.value(forKey: "displayID") as? NSNumber)?.uint32Value ?? 0
        guard id != 0 else {
            Self.logger.error("Virtual display returned invalid displayID 0.")
            return nil
        }

        self.displayObject = disp
        self.displayID = id
        self.width = w
        self.height = h
        Self.logger.info("Created virtual portrait display id=\(id, privacy: .public) \(w, privacy: .public)x\(h, privacy: .public)")
        return id
    }

    public func destroy() {
        guard let obj = displayObject else {
            displayID = 0
            width = 0
            height = 0
            return
        }
        let oldID = displayID
        displayObject = nil
        displayID = 0
        width = 0
        height = 0
        Self.logger.info("Destroying virtual portrait display id=\(oldID, privacy: .public)")
        // CGVirtualDisplay registers its queue on main; releasing it asynchronously on main
        // ensures CoreGraphics tears down the virtual display immediately.
        DispatchQueue.main.async {
            _ = obj
        }
    }

    deinit {
        destroy()
    }
}

