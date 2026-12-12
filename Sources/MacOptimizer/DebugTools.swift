import SwiftUI
import AppKit

/// Developer diagnostics, read-only:
///   MacOptimizer --selftest        runs every scanner and prints a summary
///   MacOptimizer --snapshot <dir>  renders each section's intro screen to PNG
@MainActor
enum DebugTools {
    static func handle() -> Bool {
        let args = CommandLine.arguments
        if args.contains("--selftest") { selftest(); return true }
        if let i = args.firstIndex(of: "--space-bench"), i + 1 < args.count {
            let start = Date()
            let n = SpaceScanner.scan(URL(fileURLWithPath: args[i + 1]), progress: ScanProgress())
            print(String(format: "%.1fs  %@  items=%d", Date().timeIntervalSince(start), Fmt.bytes(n.size), n.itemCount))
            for c in n.children.prefix(12) { print("  \(c.name)  \(Fmt.bytes(c.size))") }
            var ru = rusage_info_v4()
            _ = withUnsafeMutablePointer(to: &ru) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
            print("footprint now: \(Fmt.bytes(Int64(Memory.ownFootprint)))  peak: \(Fmt.bytes(Int64(ru.ri_lifetime_max_phys_footprint)))")
            return true
        }
        if args.contains("--dev-selftest") {
            var t = Date()
            for m in AIModelScanner.scan() {
                print("[\(m.source.rawValue)] \(m.name)  \(Fmt.bytes(m.size))  partagé=\(Fmt.bytes(m.sharedSize))  \(m.detail)  utilisé=\(m.lastUsed.map(Fmt.date) ?? "-")  fichiers=\(m.paths.count)")
            }
            print(String(format: "modèles: %.1fs", Date().timeIntervalSince(t))); t = Date()
            let projects = DevProjectScanner.scan(root: FS.home, progress: ScanProgress())
            for p in projects.prefix(15) {
                print("\(p.name)  \(Fmt.bytes(p.total))  \(p.lastActivity.map(Fmt.date) ?? "-")  \(p.artifacts.map { "\($0.name)=\(Fmt.bytes($0.size)) [\($0.risk.label)]" }.joined(separator: ", "))")
            }
            print(String(format: "projets: %d, %@, %.1fs", projects.count, Fmt.bytes(projects.reduce(0) { $0 + $1.total }), Date().timeIntervalSince(t)))
            print("docker: \(Docker.state)")
            return true
        }
        if let i = args.firstIndex(of: "--fda-probe"), i + 1 < args.count { fdaProbe(args[i + 1]); return true }
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count { snapshot(to: args[i + 1]); return true }
        if let i = args.firstIndex(of: "--icon"), i + 1 < args.count { makeIcon(args[i + 1]); return true }
        return false
    }

    static func fdaProbe(_ out: String) {
        var lines: [String] = []
        for p in ["Library/Application Support/com.apple.TCC/TCC.db", "Library/Safari", "Library/Safari/Bookmarks.plist",
                  "Library/Mail", "Library/Messages", "Library/Containers/com.apple.mail", "Library/Cookies", ".Trash",
                  "Library/Containers/com.apple.Safari/Data/Library/Cookies"] {
            let u = FS.home.appendingPathComponent(p)
            let exists = FS.fm.fileExists(atPath: u.path)
            let list = (try? FS.fm.contentsOfDirectory(atPath: u.path)) != nil
            var openOK = false
            if let h = FileHandle(forReadingAtPath: u.path) { openOK = true; try? h.close() }
            lines.append("\(p): exists=\(exists) list=\(list) open=\(openOK)")
        }
        let sys = "/Library/Application Support/com.apple.TCC/TCC.db"
        lines.append("system TCC open=\(FileHandle(forReadingAtPath: sys) != nil)")
        lines.append("hasFullDiskAccess=\(FS.hasFullDiskAccess)")
        try? lines.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
    }

    static func selftest() {
        func t(_ name: String, _ block: () -> String) {
            let start = Date()
            let r = block()
            print(String(format: "%-22@ %6.2fs  %@", name as NSString, Date().timeIntervalSince(start), r))
        }
        t("FullDiskAccess") { "\(FS.hasFullDiskAccess)" }
        t("Junk") {
            JunkScanner.specs.map { s in let c = s.category(); return "\(s.id)=\(c.items.count)/\(Fmt.bytes(c.total))" }.joined(separator: " ")
        }
        t("Risk (dev)") {
            let c = JunkScanner.specs.first { $0.id == "dev" }!.category()
            return c.items.map { "\($0.name)=\($0.risk.label)\(c.selected.contains($0.id) ? "✓" : "")" }.joined(separator: " ")
        }
        t("Privacy") { PrivacyScanner.scan().map { "\($0.id)=\($0.items.count)" }.joined(separator: " ") }
        t("Security") { SecurityScanner.run().map { "\($0.id)=\($0.ok.map { $0 ? "ok" : "KO" } ?? "?")" }.joined(separator: " ") }
        t("Launch items") {
            let l = LaunchScanner.scan()
            let byStatus = Dictionary(grouping: l, by: \.status.label).mapValues(\.count)
            return "\(l.count) \(byStatus) " + l.filter { $0.status.isWarning }.prefix(5).map { "[\($0.status.label)] \($0.label)" }.joined(separator: ", ")
        }
        t("Login items") { let r = LoginItems.list(); return "\(r.items.map(\.name)) err=\(r.error ?? "-")" }
        t("Processes") { "\(ProcessLister.list().count) procs" }
        var apps: [AppEntry] = []
        t("Apps") { apps = AppScanner.list(); return "\(apps.count) apps" }
        t("Related(first 3rd-party)") {
            guard let a = apps.first(where: { !$0.isApple }) else { return "-" }
            return "\(a.name): " + AppScanner.relatedFiles(for: a).map(\.label!).prefix(6).joined(separator: ", ")
        }
        t("Leftovers") { AppScanner.leftovers(installedApps: apps).map { "\($0.title)=\($0.items.count)" }.joined(separator: " ") }
        t("Brew outdated") { Brew.outdated().map { "\($0.name) \($0.installed)->\($0.current)" }.prefix(8).joined(separator: ", ") }
        t("Space (Downloads)") {
            let n = SpaceScanner.scan(FS.home.appendingPathComponent("Downloads"), progress: ScanProgress())
            return "\(Fmt.bytes(n.size)) top: " + n.children.prefix(3).map { "\($0.name) \(Fmt.bytes($0.size))" }.joined(separator: ", ")
        }
        t("Clutter (Downloads)") {
            let r = ClutterScanner.scan(root: FS.home.appendingPathComponent("Downloads"), largeThreshold: 50_000_000, progress: ScanProgress())
            return "large=\(r.large.count) dup=\(r.duplicates.count) similar=\(r.similar.count) dl=\(r.downloads.count)"
        }
        let m = SystemMonitor.shared
        m.refresh()
        t("Monitor") { "cpu=\(Fmt.percent(m.cpu)) mem=\(Fmt.bytes(Int64(m.memUsed)))/\(Fmt.bytes(Int64(m.memTotal))) disk free=\(Fmt.bytes(m.diskFree)) battery=\(m.battery.present ? Fmt.percent(m.battery.percent) : "none") health=\(m.battery.health.map { Fmt.percent($0) } ?? "-") cycles=\(m.battery.cycles ?? -1)" }
    }

    /// Renders AppLogo into an .icns (macOS icon grid: 824 px body in a 1024 px canvas).
    static func makeIcon(_ out: String) {
        let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
        try? FileManager.default.removeItem(at: iconset)
        try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let px = CGFloat(base * scale)
                let view = AppLogo(size: px * 0.805)
                    .shadow(color: .black.opacity(0.35), radius: px * 0.02, y: px * 0.012)
                    .frame(width: px, height: px)
                let r = ImageRenderer(content: view)
                r.scale = 1
                guard let cg = r.cgImage else { continue }
                let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
                let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                try? png?.write(to: iconset.appendingPathComponent(name))
            }
        }
        let r = Shell.run("/usr/bin/iconutil", ["-c", "icns", iconset.path, "-o", out])
        print(r.ok ? "icon written to \(out)" : "iconutil failed: \(r.err)")
    }

    static func snapshot(to dir: String) {
        VisualEffect.offscreen = true
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for s in AppSection.allCases {
            let view = SnapshotFrame(section: s)
                .environmentObject(SystemMonitor.shared)
                .environmentObject(ActivityLog.shared)
                .frame(width: 1240, height: 780)
            let r = ImageRenderer(content: view)
            r.scale = 1
            if let img = r.nsImage, let tiff = img.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(s.rawValue).png"))
            }
        }
        // Space Lens results (bubbles) on a real scan of /Applications.
        let vm = SpaceLensVM()
        let node = SpaceScanner.scan(URL(fileURLWithPath: "/Applications"), progress: ScanProgress())
        vm.root = node; vm.current = node; vm.phase = .results
        let view = HStack(spacing: 0) {
            Sidebar(selection: .constant(.space)).frame(width: 232)
            SpaceLensView(vm: vm).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, 14)
        }
        .background(AppBackground(section: .space))
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .environmentObject(SystemMonitor.shared).environmentObject(ActivityLog.shared)
        .frame(width: 1240, height: 780)
        let r = ImageRenderer(content: view)
        if let img = r.nsImage, let tiff = img.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("space-results.png"))
        }
        // Development results on real data, one image per tab.
        let dvm = DevVM()
        dvm.setModels(AIModelScanner.scan())
        dvm.setProjects(DevProjectScanner.scan(root: FS.home, progress: ScanProgress()))
        dvm.setDocker(.stopped, Docker.Report())
        dvm.phase = .results
        for (tab, file) in [(DevTab.models, "dev-models"), (.projects, "dev-projects"), (.docker, "dev-docker")] {
            dvm.tab = tab
            let v = HStack(spacing: 0) {
                Sidebar(selection: .constant(.devtools)).frame(width: 232)
                DevView(vm: dvm).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, 14)
            }
            .background(AppBackground(section: .devtools))
            .foregroundStyle(.white).environment(\.colorScheme, .dark)
            .environmentObject(SystemMonitor.shared).environmentObject(ActivityLog.shared)
            .frame(width: 1240, height: 780)
            let rr = ImageRenderer(content: v)
            if let img = rr.nsImage, let tiff = img.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(file).png"))
            }
        }
        print("snapshots written to \(dir)")
    }
}

private struct SnapshotFrame: View {
    let section: AppSection
    var body: some View {
        HStack(spacing: 0) {
            Sidebar(selection: .constant(section)).frame(width: 232)
            content.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, 14)
        }
        .background(AppBackground(section: section))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder var content: some View {
        switch section {
        case .smart: SmartCareView(vm: SmartCareVM(), cleanupVM: CleanupVM()) { _ in }
        case .cleanup: CleanupView(vm: CleanupVM())
        case .protection: ProtectionView(vm: ProtectionVM())
        case .performance: PerformanceView(vm: PerformanceVM())
        case .applications: ApplicationsView(vm: ApplicationsVM())
        case .clutter: ClutterView(vm: ClutterVM())
        case .space: SpaceLensView(vm: SpaceLensVM())
        case .devtools: DevView(vm: DevVM())
        case .monitor: MonitorView()
        case .activity: ActivityView()
        }
    }
}
