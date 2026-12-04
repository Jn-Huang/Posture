import AppKit
import IOKit

/// Which desk setup you're in, from the displays that are connected: "MacBook" alone, or
/// "MacBook + Studio Display" with the laptop next to the monitor. Each setup keeps its own posture
/// calibration, so moving between them needs no action.
struct DisplaySetup: Equatable {
    var key: String
    var name: String
    /// Lid closed (clamshell): the built-in camera can't see you.
    var lidClosed: Bool

    static func current() -> DisplaySetup {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count)
        var builtin = false
        var externals: [(key: String, name: String)] = []
        for id in ids.prefix(Int(count)) {
            // A mirror shows the same picture; it isn't a separate place to look.
            if CGDisplayMirrorsDisplay(id) != kCGNullDirectDisplay { continue }
            if CGDisplayIsBuiltin(id) != 0 {
                builtin = true
                continue
            }
            let key = "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
            let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
            externals.append((key, screen?.localizedName ?? "Display"))
        }
        externals.sort { $0.key < $1.key }
        let lid = isLidClosed()
        let key = ([builtin || !lid ? "builtin" : "closed"] + externals.map(\.key)).joined(separator: "+")
        let name = (["MacBook"] + externals.map(\.name)).joined(separator: " + ")
        return DisplaySetup(key: key, name: name, lidClosed: lid)
    }

    static func isLidClosed() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
        return (value as? Bool) ?? false
    }
}
