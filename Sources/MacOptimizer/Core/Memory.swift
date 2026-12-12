import Foundation
import Darwin
import AppKit

enum Memory {
    /// Returns freed-but-cached malloc pages to the system (called after big scans).
    static func relief() {
        malloc_zone_pressure_relief(nil, 0)
    }

    /// Physical footprint, the figure Activity Monitor shows in its "Memory" column.
    /// Available for the user's own processes; nil for others (root, other users).
    static func footprint(pid: Int32) -> UInt64? {
        var info = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return r == 0 ? info.ri_phys_footprint : nil
    }

    static var ownFootprint: UInt64 { footprint(pid: getpid()) ?? 0 }
}

/// Small shared icon cache: NSWorkspace icons carry many large representations.
enum IconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 400
        return c
    }()

    static func icon(_ path: String) -> NSImage {
        if let i = cache.object(forKey: path as NSString) { return i }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 64, height: 64)
        cache.setObject(img, forKey: path as NSString)
        return img
    }
}
