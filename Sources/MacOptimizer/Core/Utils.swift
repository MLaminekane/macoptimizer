import Foundation
import AppKit

// MARK: - Formatting

enum Fmt {
    /// French units, decimal like the Finder: "248,3 Go", "12 Mo", "0 octet".
    static func bytes(_ b: Int64) -> String {
        let v = Double(max(0, b))
        if v < 1000 { return b <= 1 ? "\(max(0, b)) octet" : "\(b) octets" }
        let units = ["Ko", "Mo", "Go", "To", "Po"]
        var x = v / 1000, i = 0
        while x >= 999.95 && i < units.count - 1 { x /= 1000; i += 1 }
        let digits = i == 0 ? 0 : (x < 10 ? (i >= 2 ? 2 : 1) : (x < 100 ? 1 : (i >= 2 ? 1 : 0)))
        return number(x, digits) + "\u{00A0}" + units[i]
    }

    /// RAM is counted in binary units (a "24 Go" Mac has 24 × 1024³ bytes), like Activity Monitor.
    static func memory(_ b: UInt64, unit: Bool = true) -> String {
        let g = Double(b) / 1_073_741_824
        return number(g, g < 10 ? 2 : 1) + (unit ? "\u{00A0}Go" : "")
    }

    private static let numberFormatters: [NumberFormatter] = (0...2).map { d in
        let f = NumberFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.numberStyle = .decimal
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = d
        return f
    }

    static func number(_ x: Double, _ digits: Int) -> String {
        numberFormatters[min(2, max(0, digits))].string(from: NSNumber(value: x)) ?? String(format: "%.\(digits)f", x)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static func date(_ d: Date?) -> String {
        guard let d else { return "—" }
        return dateFormatter.string(from: d)
    }

    static func dateTime(_ d: Date) -> String { dateTimeFormatter.string(from: d) }

    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    static func duration(_ s: TimeInterval) -> String {
        let total = Int(s)
        let d = total / 86400, h = (total % 86400) / 3600, m = (total % 3600) / 60
        if d > 0 { return "\(d) j \(h) h" }
        if h > 0 { return "\(h) h \(m) min" }
        return "\(m) min"
    }

    static func rate(_ bytesPerSec: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesPerSec), countStyle: .file) + "/s"
    }
}

// MARK: - File system helpers

enum FS {
    static let fm = FileManager.default
    static var home: URL { fm.homeDirectoryForCurrentUser }
    static var library: URL { home.appendingPathComponent("Library") }

    private static let sizeKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
    ]

    /// Allocated size on disk, recursive for directories and packages.
    static func size(_ url: URL) -> Int64 {
        guard let rv = try? url.resourceValues(forKeys: sizeKeys) else { return 0 }
        if rv.isSymbolicLink == true { return 0 }
        if rv.isDirectory != true {
            return Int64(rv.totalFileAllocatedSize ?? rv.fileAllocatedSize ?? 0)
        }
        var total: Int64 = 0
        if let en = fm.enumerator(at: url, includingPropertiesForKeys: Array(sizeKeys), options: [],
                                  errorHandler: { _, _ in true }) {
            // Drain autoreleased URL objects as we go: without this, sizing a big
            // folder keeps millions of temporary objects alive until the end.
            var done = false
            while !done {
                autoreleasepool {
                    for _ in 0..<2000 {
                        guard let f = en.nextObject() as? URL else { done = true; return }
                        if let v = try? f.resourceValues(forKeys: sizeKeys), v.isDirectory != true, v.isSymbolicLink != true {
                            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
                        }
                    }
                }
            }
        }
        return total
    }

    static func children(_ url: URL) -> [URL] {
        (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [])) ?? []
    }

    static func canList(_ url: URL) -> Bool {
        (try? fm.contentsOfDirectory(atPath: url.path)) != nil
    }

    static func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }

    static func isDir(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    static func modDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    static func tilde(_ path: String) -> String {
        let h = home.path
        return path.hasPrefix(h) ? "~" + path.dropFirst(h.count) : path
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func icon(_ url: URL) -> NSImage { IconCache.icon(url.path) }

    static func reveal(_ urls: [URL]) { NSWorkspace.shared.activateFileViewerSelecting(urls) }

    static func open(_ string: String) {
        if let u = URL(string: string) { NSWorkspace.shared.open(u) }
    }

    /// Full Disk Access probe: these locations are readable only with FDA.
    /// Several are tried because their presence varies between macOS versions.
    static var hasFullDiskAccess: Bool {
        let dirs = ["Library/Safari", "Library/Mail", "Library/Messages", "Library/Containers/com.apple.Safari/Data/Library/Cookies"]
        for d in dirs {
            let u = home.appendingPathComponent(d)
            if fm.fileExists(atPath: u.path), (try? fm.contentsOfDirectory(atPath: u.path)) != nil { return true }
        }
        for f in ["/Library/Application Support/com.apple.TCC/TCC.db",
                  home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path] {
            if let h = FileHandle(forReadingAtPath: f) { try? h.close(); return true }
        }
        return false
    }

    /// Touching a protected location makes macOS list the app (switched off) in
    /// Full Disk Access, so the user only has to flip the switch instead of using "+".
    static func registerForFullDiskAccess() {
        for p in ["Library/Safari/Bookmarks.plist", "Library/Mail", "Library/Messages",
                  "Library/Containers/com.apple.mail", "Library/Application Support/com.apple.TCC/TCC.db"] {
            let u = home.appendingPathComponent(p)
            _ = try? fm.contentsOfDirectory(atPath: u.path)
            if let h = FileHandle(forReadingAtPath: u.path) { try? h.close() }
        }
    }

    static func openFullDiskAccessSettings() {
        registerForFullDiskAccess()
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
    }

    /// "App Management": required by macOS to delete or modify other apps, even as root.
    static func openAppManagementSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")
    }

    static func openAutomationSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
    }

    /// Quits and reopens the app (needed for macOS to apply a new Full Disk Access grant).
    static func relaunch() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.7; /usr/bin/open \(shellQuote(path))"]
        try? p.run()
        NSApp.terminate(nil)
    }

    /// Ask Finder to move an item to the Trash (it prompts for a password when needed).
    @discardableResult
    static func trashViaFinder(_ url: URL) -> Bool {
        let script = "tell application \"Finder\" to delete (POSIX file \(appleScriptString(url.path)) as alias)"
        return Shell.osascript(script).ok
    }

    static func chooseFolder(start: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = start ?? home
        panel.prompt = "Choisir"
        return panel.runModal() == .OK ? panel.url : nil
    }
}

// MARK: - Shell

struct ShellResult {
    let status: Int32
    let out: String
    let err: String
    var ok: Bool { status == 0 }
    var combined: String { (out + "\n" + err).trimmingCharacters(in: .whitespacesAndNewlines) }
}

private final class DataBox: @unchecked Sendable { var data = Data() }

enum Shell {
    static var defaultEnv: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = extra + ":" + (env["PATH"] ?? "")
        return env
    }

    @discardableResult
    static func run(_ exe: String, _ args: [String] = [], env: [String: String] = [:]) -> ShellResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        var e = defaultEnv
        for (k, v) in env { e[k] = v }
        p.environment = e
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch {
            return ShellResult(status: -1, out: "", err: error.localizedDescription)
        }
        let errBox = DataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            errBox.data = err.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        p.waitUntilExit()
        return ShellResult(status: p.terminationStatus,
                           out: String(decoding: outData, as: UTF8.self),
                           err: String(decoding: errBox.data, as: UTF8.self))
    }

    @discardableResult
    static func sh(_ cmd: String) -> ShellResult { run("/bin/zsh", ["-c", cmd]) }

    @discardableResult
    static func osascript(_ script: String) -> ShellResult { run("/usr/bin/osascript", ["-e", script]) }

    /// Runs a shell command as root: Touch ID when enabled, password otherwise.
    @discardableResult
    static func admin(_ cmd: String) -> ShellResult { Privileged.run(cmd) }

    /// Runs a shell command as root with the standard macOS password prompt.
    @discardableResult
    static func adminWithPassword(_ cmd: String) -> ShellResult {
        osascript("do shell script \(FS.appleScriptString(cmd)) with administrator privileges")
    }
}
