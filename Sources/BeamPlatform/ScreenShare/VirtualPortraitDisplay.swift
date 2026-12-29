import CoreGraphics
import Foundation
import os

/// Creates a temporary virtual display via CoreGraphics runtime APIs (`CGVirtualDisplay`)
/// so Android portrait screen-sharing renders a native phone-aspect macOS desktop with zero black bars.
/// Uses `Unmanaged` ObjC runtime calls to avoid the `+1` `alloc` leak so `destroy()` tears down the
/// virtual display immediately.
public final class VirtualPortraitDisplay: @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.beamlink.macos", category: "VirtualPortraitDisplay")

    private var displayObject: AnyObject?
    private var previousMainDisplayID: CGDirectDisplayID = 0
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
        desc.setValue(NSNumber(value: 0xB10C), forKey: "vendorID")
        desc.setValue(NSNumber(value: 0x0042), forKey: "productID")
        desc.setValue(NSNumber(value: 0x1001), forKey: "serialNum")
        desc.setValue(DispatchQueue.main, forKey: "queue")

        typealias AllocFn = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>
        typealias ModeInit = @convention(c) (UnsafeMutableRawPointer, Selector, UInt32, UInt32, Double) -> Unmanaged<AnyObject>?
        typealias DispInit = @convention(c) (UnsafeMutableRawPointer, Selector, AnyObject) -> Unmanaged<AnyObject>?
        typealias ApplyFn = @convention(c) (AnyObject, Selector, AnyObject) -> ObjCBool

        let allocSel = NSSelectorFromString("alloc")

        let modeAllocImp = unsafeBitCast(class_getMethodImplementation(object_getClass(modeClass), allocSel), to: AllocFn.self)
        let modePtr = modeAllocImp(modeClass, allocSel).toOpaque()
        let modeSel = NSSelectorFromString("initWithWidth:height:refreshRate:")
        let modeImp = unsafeBitCast(class_getMethodImplementation(modeClass, modeSel), to: ModeInit.self)
        guard let mode = modeImp(modePtr, modeSel, UInt32(w), UInt32(h), 60.0)?.takeRetainedValue() else {
            Self.logger.error("Failed to create CGVirtualDisplayMode.")
            return nil
        }

        let settings = settingsClass.init()
        settings.setValue(NSNumber(value: 0), forKey: "hiDPI")
        settings.setValue([mode], forKey: "modes")

        let dispAllocImp = unsafeBitCast(class_getMethodImplementation(object_getClass(displayClass), allocSel), to: AllocFn.self)
        let dispPtr = dispAllocImp(displayClass, allocSel).toOpaque()
        let dispSel = NSSelectorFromString("initWithDescriptor:")
        let dispImp = unsafeBitCast(class_getMethodImplementation(displayClass, dispSel), to: DispInit.self)
        guard let disp = dispImp(dispPtr, dispSel, desc)?.takeRetainedValue() else {
            Self.logger.error("Failed to create CGVirtualDisplay.")
            return nil
        }

        let applySel = NSSelectorFromString("applySettings:")
        let applyImp = unsafeBitCast(class_getMethodImplementation(displayClass, applySel), to: ApplyFn.self)
        guard applyImp(disp, applySel, settings).boolValue else {
            Self.logger.error("CGVirtualDisplay applySettings returned false.")
            return nil
        }

        let id = (disp.value(forKey: "displayID") as? NSNumber)?.uint32Value ?? 0
        guard id != 0 else {
            Self.logger.error("Virtual display returned invalid displayID 0.")
            return nil
        }

        let prevMain = CGMainDisplayID()
        self.displayObject = disp
        self.displayID = id
        self.width = w
        self.height = h
        if prevMain != 0 && prevMain != id {
            self.previousMainDisplayID = prevMain
            var cfg: CGDisplayConfigRef?
            if CGBeginDisplayConfiguration(&cfg) == .success {
                CGConfigureDisplayOrigin(cfg, id, 0, 0)
                CGConfigureDisplayOrigin(cfg, prevMain, Int32(w), 0)
                CGCompleteDisplayConfiguration(cfg, .forSession)
            }
        }
        Self.logger.info("Created virtual portrait display id=\(id, privacy: .public) \(w, privacy: .public)x\(h, privacy: .public) (primary for Dock)")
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
        let prevMain = previousMainDisplayID
        previousMainDisplayID = 0
        if prevMain != 0 && prevMain != oldID {
            var cfg: CGDisplayConfigRef?
            if CGBeginDisplayConfiguration(&cfg) == .success {
                CGConfigureDisplayOrigin(cfg, prevMain, 0, 0)
                if oldID != 0 {
                    CGConfigureDisplayOrigin(cfg, oldID, -Int32(max(width, 720)), 0)
                }
                CGCompleteDisplayConfiguration(cfg, .forSession)
            }
        }
        displayObject = nil
        displayID = 0
        width = 0
        height = 0
        Self.logger.info("Destroying virtual portrait display id=\(oldID, privacy: .public)")
        if Thread.isMainThread {
            _ = obj
        } else {
            DispatchQueue.main.async {
                _ = obj
            }
        }
    }

    deinit {
        destroy()
    }
}
