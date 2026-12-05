import Foundation
import CoreGraphics

final class VirtualDisplayManager {
    private var display: CGVirtualDisplay?
    private(set) var displayID: CGDirectDisplayID = 0
    private var savedActiveOrigin: CGPoint?
    private(set) var isParked = false
    let logicalWidth: Int
    let logicalHeight: Int
    let hiDPI: Bool
    let refreshRate: Double
    let displayName: String

    var pixelWidth: Int { hiDPI ? logicalWidth * 2 : logicalWidth }
    var pixelHeight: Int { hiDPI ? logicalHeight * 2 : logicalHeight }

    init(width: Int, height: Int, refreshRate: Double, hiDPI: Bool, name: String = "ChromaBridge 4:4:4") {
        self.logicalWidth = width
        self.logicalHeight = height
        self.refreshRate = refreshRate
        self.hiDPI = hiDPI
        self.displayName = name
    }

    func start() throws {
        let desc = CGVirtualDisplayDescriptor()
        desc.name = displayName
        desc.vendorID = 0x4342 // "CB" (ChromaBridge)
        desc.productID = hiDPI ? 0x4442 : 0x4441
        desc.serialNum = 0x0001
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
            throw NSError(domain: "ChromaBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGVirtualDisplay"])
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
            throw NSError(domain: "ChromaBridge", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to apply CGVirtualDisplaySettings"])
        }

        self.display = vd
        self.displayID = vd.displayID
        self.isParked = false
    }

    /// Park the virtual display diagonally off the bottom-left corner of the main display.
    /// Keeps all macOS windows intact on the virtual display while leaving the right edge
    /// completely unobstructed for cross-machine cursor tools (e.g., Deskflow).
    func park() {
        guard displayID != 0, !isParked else { return }
        let currentBounds = CGDisplayBounds(displayID)
        savedActiveOrigin = currentBounds.origin

        let mainBounds = CGDisplayBounds(CGMainDisplayID())
        let parkX = Int32(mainBounds.minX) - Int32(logicalWidth)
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

    func stop() {
        display = nil
        displayID = 0
        isParked = false
    }
}
