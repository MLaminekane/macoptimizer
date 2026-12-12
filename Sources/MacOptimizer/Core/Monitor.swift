import Foundation
import Darwin
import IOKit
import IOKit.ps
import SwiftUI

struct BatteryInfo {
    var present = false
    var percent: Double = 0
    var charging = false
    var onAC = false
    var cycles: Int?
    var health: Double?
    var timeRemaining: Int?  // minutes
}

enum MemPressure {
    case normal, warning, critical
    var label: String {
        switch self { case .normal: "Normale"; case .warning: "Élevée"; case .critical: "Critique" }
    }
}

@MainActor
final class SystemMonitor: ObservableObject {
    static let shared = SystemMonitor()

    @Published var cpu: Double = 0
    @Published var cpuHistory: [Double] = []
    @Published var memUsed: UInt64 = 0
    @Published var memTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    @Published var memHistory: [Double] = []
    @Published var swapUsed: UInt64 = 0
    @Published var diskTotal: Int64 = 0
    @Published var diskFree: Int64 = 0          // what macOS can give (includes purgeable)
    @Published var diskFreeNow: Int64 = 0       // free right now, without purging
    @Published var volumeName = "Macintosh HD"
    @Published var memPressure: MemPressure = .normal
    @Published var battery = BatteryInfo()
    @Published var netIn: Double = 0
    @Published var netOut: Double = 0
    @Published var uptime: TimeInterval = 0
    @Published var thermal: ProcessInfo.ThermalState = .nominal

    private var prevTicks: (UInt64, UInt64)?
    private var prevNet: (UInt64, UInt64, Date)?
    private var timer: Timer?
    private var tick = 0

    private init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    var memFraction: Double { memTotal > 0 ? Double(memUsed) / Double(memTotal) : 0 }
    var diskPurgeable: Int64 { max(0, diskFree - diskFreeNow) }
    var diskFreeFraction: Double { diskTotal > 0 ? Double(diskFree) / Double(diskTotal) : 1 }
    var diskUsedFraction: Double { diskTotal > 0 ? Double(diskTotal - diskFree) / Double(diskTotal) : 0 }

    func refresh() {
        cpu = Self.cpuSample(&prevTicks)
        cpuHistory = Array((cpuHistory + [cpu]).suffix(90))
        let mem = Self.memory()
        memUsed = mem.used
        swapUsed = mem.swap
        memPressure = Self.pressure()
        memHistory = Array((memHistory + [memFraction]).suffix(90))
        uptime = ProcessInfo.processInfo.systemUptime
        thermal = ProcessInfo.processInfo.thermalState

        let net = Self.networkBytes()
        let now = Date()
        if let p = prevNet {
            let dt = now.timeIntervalSince(p.2)
            if dt > 0 {
                netIn = Double(net.0 >= p.0 ? net.0 - p.0 : 0) / dt
                netOut = Double(net.1 >= p.1 ? net.1 - p.1 : 0) / dt
            }
        }
        prevNet = (net.0, net.1, now)

        if tick % 5 == 0 {
            if let rv = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                                                                .volumeAvailableCapacityKey, .volumeLocalizedNameKey]) {
                diskTotal = Int64(rv.volumeTotalCapacity ?? 0)
                diskFree = rv.volumeAvailableCapacityForImportantUsage ?? 0
                diskFreeNow = Int64(rv.volumeAvailableCapacity ?? 0)
                if let n = rv.volumeLocalizedName, !n.isEmpty { volumeName = n }
            }
            battery = Self.batteryInfo()
        }
        tick += 1
    }

    // MARK: Samplers

    static func cpuSample(_ prev: inout (UInt64, UInt64)?) -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return 0 }
        let user = UInt64(info.cpu_ticks.0), sys = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        let busy = user + sys + nice
        let total = busy + idle
        defer { prev = (busy, total) }
        guard let p = prev, total > p.1 else { return 0 }
        return min(1, max(0, Double(busy - p.0) / Double(total - p.1)))
    }

    static func memory() -> (used: UInt64, swap: UInt64) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        var used: UInt64 = 0
        if r == KERN_SUCCESS {
            let page = UInt64(vm_kernel_page_size)
            let app = UInt64(stats.internal_page_count) - UInt64(min(stats.purgeable_count, stats.internal_page_count))
            used = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        }
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        return (used, swap.xsu_used)
    }

    /// The kernel's own verdict, the same one Activity Monitor graphs.
    static func pressure() -> MemPressure {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return .normal }
        return level >= 4 ? .critical : level >= 2 ? .warning : .normal
    }

    static func networkBytes() -> (UInt64, UInt64) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }
        var inB: UInt64 = 0, outB: UInt64 = 0
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let ifa = p.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
               let data = ifa.ifa_data {
                let name = String(cString: ifa.ifa_name)
                if !name.hasPrefix("lo") {
                    let d = data.assumingMemoryBound(to: if_data.self).pointee
                    inB += UInt64(d.ifi_ibytes)
                    outB += UInt64(d.ifi_obytes)
                }
            }
            ptr = ifa.ifa_next
        }
        return (inB, outB)
    }

    static func batteryInfo() -> BatteryInfo {
        var b = BatteryInfo()
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return b }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            b.present = true
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            b.percent = max > 0 ? Double(cur) / Double(max) : 0
            b.charging = d[kIOPSIsChargingKey] as? Bool ?? false
            b.onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            if let t = d[kIOPSTimeToEmptyKey] as? Int, t > 0 { b.timeRemaining = t }
        }
        if b.present {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if service != 0 {
                defer { IOObjectRelease(service) }
                func prop(_ k: String) -> Int? {
                    IORegistryEntryCreateCFProperty(service, k as CFString, kCFAllocatorDefault, 0)?
                        .takeRetainedValue() as? Int
                }
                let batteryData = IORegistryEntryCreateCFProperty(service, "BatteryData" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any] ?? [:]
                func value(_ k: String) -> Int? { prop(k) ?? (batteryData[k] as? Int) }
                b.cycles = value("CycleCount")
                if let design = value("DesignCapacity"), design > 0,
                   let raw = value("AppleRawMaxCapacity") ?? value("FullChargeCapacity") ?? value("NominalChargeCapacity") {
                    b.health = min(1, Double(raw) / Double(design))
                }
            }
        }
        return b
    }
}

// MARK: - Activity log

struct ActivityEntry: Codable, Identifiable {
    var id = UUID()
    let date: Date
    let module: String
    let title: String
    let bytes: Int64
}

@MainActor
final class ActivityLog: ObservableObject {
    static let shared = ActivityLog()
    @Published private(set) var entries: [ActivityEntry] = []

    private var fileURL: URL {
        let dir = FS.library.appendingPathComponent("Application Support/MacOptimizer")
        try? FS.fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("activity.json")
    }

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let list = try? JSONDecoder().decode([ActivityEntry].self, from: data) {
            entries = list
        }
    }

    var totalFreed: Int64 { entries.reduce(0) { $0 + $1.bytes } }

    func add(_ module: String, _ title: String, bytes: Int64 = 0) {
        entries.insert(ActivityEntry(date: Date(), module: module, title: title, bytes: bytes), at: 0)
        save()
    }

    func clear() { entries = []; save() }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: fileURL) }
    }
}
