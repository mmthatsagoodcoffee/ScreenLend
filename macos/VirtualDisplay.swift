import Foundation
import CoreGraphics

final class VirtualDisplayManager {
    private var display: CGVirtualDisplay?
    private(set) var displayID: CGDirectDisplayID = 0
    private var savedActiveOrigin: CGPoint?
    private(set) var isParked = false
    private(set) var isMirroring = false
    let logicalWidth: Int
    let logicalHeight: Int
    let hiDPI: Bool
    let refreshRate: Double
    let displayName: String
    /// 1 for the first ScreenLend display, 2 for the second: macOS tells them apart by it.
    let serial: UInt32

    var pixelWidth: Int { hiDPI ? logicalWidth * 2 : logicalWidth }
    var pixelHeight: Int { hiDPI ? logicalHeight * 2 : logicalHeight }

    init(width: Int, height: Int, refreshRate: Double, hiDPI: Bool, name: String = "ScreenLend", serial: UInt32 = 1) {
        self.logicalWidth = width
        self.logicalHeight = height
        self.refreshRate = refreshRate
        self.hiDPI = hiDPI
        self.displayName = name
        self.serial = max(1, serial)
    }

    func start() throws {
        let desc = CGVirtualDisplayDescriptor()
        desc.name = displayName
        desc.vendorID = 0x534C // "SL" (ScreenLend)
        desc.productID = hiDPI ? 0x4442 : 0x4441
        desc.serialNum = serial
        desc.maxPixelsWide = UInt32(pixelWidth)
        desc.maxPixelsHigh = UInt32(pixelHeight)
        // Standard 24-inch 16:9 physical size (527mm x 296mm)
        desc.sizeInMillimeters = CGSize(width: 527.0, height: 296.0)
        // Standard sRGB / ITU-R BT.709 primaries
        desc.redPrimary = CGPoint(x: 0.6400, y: 0.3300)
        desc.greenPrimary = CGPoint(x: 0.3000, y: 0.6000)
        desc.bluePrimary = CGPoint(x: 0.1500, y: 0.0600)
        desc.whitePoint = CGPoint(x: 0.3127, y: 0.3290)
        desc.queue = DispatchQueue.main

        guard let vd = CGVirtualDisplay(descriptor: desc), vd.displayID != 0 else {
            throw NSError(domain: "ScreenLend", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGVirtualDisplay"])
        }

        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = hiDPI ? 1 : 0
        var modes: [CGVirtualDisplayMode] = [
            CGVirtualDisplayMode(width: UInt(logicalWidth), height: UInt(logicalHeight), refreshRate: CGFloat(refreshRate))
        ]
        if hiDPI {
            modes.append(CGVirtualDisplayMode(width: UInt(pixelWidth), height: UInt(pixelHeight), refreshRate: CGFloat(refreshRate)))
        }
        settings.modes = modes

        guard vd.apply(settings) else {
            throw NSError(domain: "ScreenLend", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to apply CGVirtualDisplaySettings"])
        }

        self.display = vd
        self.displayID = vd.displayID
        self.isParked = false
    }

    /// Park the virtual display diagonally off the bottom-left corner of the main display.
    /// Keeps all macOS windows intact on the virtual display while leaving the right edge
    /// completely unobstructed for cross-machine cursor tools (e.g., Deskflow).
    func park() {
        // A mirrored display has no place of its own on the desktop, so there is nothing to move.
        guard displayID != 0, !isParked, !isMirroring else { return }
        let currentBounds = CGDisplayBounds(displayID)
        savedActiveOrigin = currentBounds.origin

        let mainBounds = CGDisplayBounds(CGMainDisplayID())
        // Each ScreenLend display parks in its own spot, side by side.
        let parkX = Int32(mainBounds.minX) - Int32(logicalWidth) * Int32(serial)
        let parkY = Int32(mainBounds.maxY)

        var cfg: CGDisplayConfigRef?
        if CGBeginDisplayConfiguration(&cfg) == .success, let c = cfg {
            CGConfigureDisplayOrigin(c, displayID, parkX, parkY)
            if CGCompleteDisplayConfiguration(c, .forSession) == .success {
                isParked = true
                fputs("[display] parked ID=\(displayID) from (\(Int(currentBounds.origin.x)),\(Int(currentBounds.origin.y))) -> (\(parkX),\(parkY))\n", stderr)
            } else {
                CGCancelDisplayConfiguration(c)
            }
        }
    }

    /// Restore the virtual display back to its saved active position.
    func unpark() {
        guard displayID != 0, isParked else { return }
        let mainBounds = CGDisplayBounds(CGMainDisplayID())
        let target = savedActiveOrigin ?? CGPoint(x: mainBounds.maxX, y: mainBounds.minY)

        var cfg: CGDisplayConfigRef?
        if CGBeginDisplayConfiguration(&cfg) == .success, let c = cfg {
            CGConfigureDisplayOrigin(c, displayID, Int32(target.x), Int32(target.y))
            if CGCompleteDisplayConfiguration(c, .forSession) == .success {
                isParked = false
                fputs("[display] unparked ID=\(displayID) -> (\(Int(target.x)),\(Int(target.y)))\n", stderr)
            } else {
                CGCancelDisplayConfiguration(c)
            }
        }
    }

    /// Mirror: the virtual display shows the same picture as the Mac's main display.
    /// Extend: it is a separate desktop again. Lasts for this login session only.
    @discardableResult
    func setMirroring(_ on: Bool) -> Bool {
        guard displayID != 0 else { return false }
        if on == isMirroring { return true }
        let main = CGMainDisplayID()
        if on && main == displayID {
            fputs("[display] cannot mirror: the ScreenLend display is the main display\n", stderr)
            return false
        }
        if on { unpark() }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let c = cfg else { return false }
        CGConfigureDisplayMirrorOfDisplay(c, displayID, on ? main : kCGNullDirectDisplay)
        guard CGCompleteDisplayConfiguration(c, .forSession) == .success else {
            CGCancelDisplayConfiguration(c)
            fputs("[display] could not switch to \(on ? "mirror" : "extend")\n", stderr)
            return false
        }
        isMirroring = on
        fputs("[display] \(on ? "mirroring main display \(main)" : "extended display")\n", stderr)
        return true
    }

    func stop() {
        display = nil
        displayID = 0
        isParked = false
        isMirroring = false
    }
}
