import Foundation
import AppKit
import CoreServices

struct AppEntry: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let name: String
    let bundleId: String?
    let version: String?
    var size: Int64 = 0
    var lastUsed: Date?
    var isApple: Bool { bundleId?.hasPrefix("com.apple.") ?? false }
}

enum AppScanner {
    static func list() -> [AppEntry] {
        let roots = [URL(fileURLWithPath: "/Applications"), FS.home.appendingPathComponent("Applications")]
        var seen = Set<String>()
        var apps: [AppEntry] = []

        func add(_ u: URL) {
            guard u.pathExtension == "app", !seen.contains(u.path) else { return }
            seen.insert(u.path)
            let b = Bundle(url: u)
            let info = b?.infoDictionary ?? [:]
            let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
                ?? u.deletingPathExtension().lastPathComponent
            apps.append(AppEntry(url: u, name: u.deletingPathExtension().lastPathComponent.isEmpty ? name : u.deletingPathExtension().lastPathComponent,
                                 bundleId: b?.bundleIdentifier,
                                 version: info["CFBundleShortVersionString"] as? String,
                                 lastUsed: lastUsed(u)))
        }

        for root in roots {
            for c in FS.children(root) {
                if c.pathExtension == "app" { add(c) }
                else if FS.isDir(c) { FS.children(c).forEach(add) }  // e.g. /Applications/Utilities, vendor folders
            }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func lastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    static let libraryDirs = [
        "Application Support", "Caches", "Preferences", "Preferences/ByHost", "Containers", "Group Containers",
        "Saved Application State", "Logs", "HTTPStorages", "WebKit", "Cookies", "LaunchAgents", "Application Scripts",
    ]

    /// Support files left by an app in the user's and the local Library.
    static func relatedFiles(for app: AppEntry) -> [CleanItem] {
        guard let bid = app.bundleId?.lowercased(), !bid.isEmpty else { return [] }
        let appName = app.name.lowercased()
        var out: [CleanItem] = []
        var seen = Set<String>()

        func matches(_ name: String, dir: String) -> Bool {
            var n = name.lowercased()
            for ext in [".plist", ".savedstate", ".binarycookies"] where n.hasSuffix(ext) {
                n = String(n.dropLast(ext.count))
            }
            if n == bid || n.hasPrefix(bid + ".") || n.hasSuffix("." + bid) || n.hasPrefix(bid + "_") { return true }
            if ["application support", "caches", "logs"].contains(dir.lowercased()), n == appName { return true }
            return false
        }

        let bases = [FS.library, URL(fileURLWithPath: "/Library")]
        for base in bases {
            for d in libraryDirs + ["LaunchDaemons", "PrivilegedHelperTools"] {
                let dir = base.appendingPathComponent(d)
                for c in FS.children(dir) where matches(c.lastPathComponent, dir: d) && !seen.contains(c.path) {
                    seen.insert(c.path)
                    out.append(CleanItem(url: c, size: FS.size(c), label: FS.tilde(c.path)))
                }
            }
        }
        return RiskAssessor.assess(out, category: "app-related").sorted { $0.size > $1.size }
    }

    static func isInstalled(_ id: String, installed: [String]) -> Bool {
        let lower = id.lowercased()
        if installed.contains(where: { $0 == lower || $0.hasPrefix(lower + ".") || lower.hasPrefix($0 + ".") }) {
            return true
        }
        var comps = id.split(separator: ".").map(String.init)
        while comps.count >= 2 {
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: comps.joined(separator: ".")) != nil { return true }
            comps.removeLast()
            if comps.count == 2 { break }
        }
        return false
    }

    /// Library entries named after bundle identifiers whose app is no longer installed.
    static func leftovers(installedApps: [AppEntry]) -> [CleanCategory] {
        var installed = installedApps.compactMap { $0.bundleId?.lowercased() }
        installed += NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() }
        for sys in ["/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices"] {
            for c in FS.children(URL(fileURLWithPath: sys)) where c.pathExtension == "app" {
                if let id = Bundle(url: c)?.bundleIdentifier?.lowercased() { installed.append(id) }
            }
        }
        let tlds: Set<String> = ["com", "org", "net", "io", "de", "fr", "co", "me", "app", "dev", "ru", "uk", "jp",
                                 "cn", "us", "ch", "nl", "se", "it", "es", "ca", "au", "at", "be", "pl", "cc", "tv", "ai", "so", "info", "eu", "company"]
        let ignoredPrefixes = ["com.apple.", "group.com.apple.", "com.microsoft.autoupdate", "org.sparkle-project"]

        var cats: [CleanCategory] = []
        for d in ["Application Support", "Caches", "Preferences", "Containers", "Group Containers",
                  "Saved Application State", "Logs", "HTTPStorages", "WebKit", "Application Scripts"] {
            let dir = FS.library.appendingPathComponent(d)
            var items: [CleanItem] = []
            for c in FS.children(dir) {
                var n = c.lastPathComponent
                for ext in [".plist", ".savedState", ".binarycookies"] where n.hasSuffix(ext) {
                    n = String(n.dropLast(ext.count))
                }
                if n.hasPrefix("group.") { n = String(n.dropFirst(6)) }
                if let r = n.range(of: #"^[A-Z0-9]{10}\."#, options: .regularExpression) { n = String(n[r.upperBound...]) }
                let comps = n.split(separator: ".")
                guard comps.count >= 2, tlds.contains(comps[0].lowercased()) else { continue }
                let lower = n.lowercased()
                if ignoredPrefixes.contains(where: { lower.hasPrefix($0) }) { continue }
                if lower.contains("apple") { continue }
                if isInstalled(n, installed: installed) { continue }
                let s = FS.size(c)
                guard s > 0 else { continue }
                items.append(CleanItem(url: c, size: s, label: c.lastPathComponent, date: FS.modDate(c)))
            }
            if !items.isEmpty {
                cats.append(CleanCategory(id: "left-\(d)", title: d, icon: "folder.badge.questionmark",
                                          detail: "Éléments de ~/Library/\(d) appartenant à des apps qui ne sont plus installées. Vérifiez avant de supprimer.",
                                          mode: .trash, items: items.sorted { $0.size > $1.size }, preselect: false))
            }
        }
        return cats
    }

    static func quit(_ app: AppEntry) {
        guard let bid = app.bundleId else { return }
        for ra in NSRunningApplication.runningApplications(withBundleIdentifier: bid) { ra.terminate() }
    }
}

// MARK: - Updates

struct OutdatedPackage: Identifiable {
    var id: String { (cask ? "cask:" : "formula:") + name }
    let name: String
    let installed: String
    let current: String
    let cask: Bool
}

enum Brew {
    static var path: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FS.fm.isExecutableFile(atPath: $0) }
    }
    static let env = ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_INSTALL_CLEANUP": "1"]

    static func outdated() -> [OutdatedPackage] {
        guard let b = path else { return [] }
        let r = Shell.run(b, ["outdated", "--json=v2", "--greedy"], env: env)
        guard let data = r.out.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }

        func versions(_ v: Any?) -> String {
            if let s = v as? String { return s }
            if let a = v as? [String] { return a.joined(separator: ", ") }
            return "?"
        }
        var out: [OutdatedPackage] = []
        for f in json["formulae"] as? [[String: Any]] ?? [] {
            out.append(OutdatedPackage(name: f["name"] as? String ?? "?", installed: versions(f["installed_versions"]),
                                       current: f["current_version"] as? String ?? "?", cask: false))
        }
        for c in json["casks"] as? [[String: Any]] ?? [] {
            out.append(OutdatedPackage(name: c["name"] as? String ?? "?", installed: versions(c["installed_versions"]),
                                       current: c["current_version"] as? String ?? "?", cask: true))
        }
        return out.sorted { $0.name < $1.name }
    }

    static func upgrade(_ p: OutdatedPackage) -> ShellResult {
        guard let b = path else { return ShellResult(status: -1, out: "", err: "Homebrew introuvable") }
        return Shell.run(b, ["upgrade"] + (p.cask ? ["--cask"] : []) + [p.name], env: env)
    }

    static func update() -> ShellResult {
        guard let b = path else { return ShellResult(status: -1, out: "", err: "Homebrew introuvable") }
        return Shell.run(b, ["update"], env: ["HOMEBREW_NO_ENV_HINTS": "1"])
    }

    static func cleanup() -> ShellResult {
        guard let b = path else { return ShellResult(status: -1, out: "", err: "Homebrew introuvable") }
        return Shell.run(b, ["cleanup", "--prune=all", "-s"], env: env)
    }
}

enum SystemUpdates {
    static func list() -> [String] {
        let r = Shell.run("/usr/sbin/softwareupdate", ["-l"])
        return (r.out + "\n" + r.err).split(separator: "\n").compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("* Label:") { return String(t.dropFirst("* Label:".count)).trimmingCharacters(in: .whitespaces) }
            return nil
        }
    }
}
