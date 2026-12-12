import Foundation
import AppKit

// MARK: - Launch agents & daemons

enum LaunchDomain: String {
    case userAgent = "Agent utilisateur"
    case globalAgent = "Agent global"
    case daemon = "Démon système"
}

enum TrustStatus: Int {
    case suspicious = 0, missing, unsigned, signed, apple

    var label: String {
        switch self {
        case .suspicious: "Suspect"
        case .missing: "Orphelin"
        case .unsigned: "Non signé"
        case .signed: "Signé"
        case .apple: "Apple"
        }
    }

    var isWarning: Bool { self.rawValue <= TrustStatus.unsigned.rawValue }
}

struct LaunchItem: Identifiable {
    var id: String { plist.path }
    let plist: URL
    let label: String
    let program: String?
    let domain: LaunchDomain
    let signer: String?
    let status: TrustStatus
    let reasons: [String]
    var disabled: Bool
    let loaded: Bool
}

enum LaunchScanner {
    static let uid = getuid()

    static let interpreters: Set<String> = [
        "/bin/sh", "/bin/bash", "/bin/zsh", "/usr/bin/env", "/usr/bin/python", "/usr/bin/python3",
        "/usr/bin/perl", "/usr/bin/ruby", "/usr/bin/osascript", "/usr/local/bin/node", "/opt/homebrew/bin/node",
    ]

    /// Names associated with well known adware / PUP families.
    static let badPatterns = [
        "mughthesec", "genieo", "vsearch", "spigot", "installmac", "advancedmaccleaner", "mackeeper",
        "pcvark", "shlayer", "bundlore", "adload", "searchmarquis", "chumsearch", "crossrider", "conduit",
        "macsearch", "weknow", "safefinder", "operatorm", "myshopcoupon", "searchbaron", "mshelper",
        "pirrit", "silverSparrow".lowercased(), "updater.dmg", "smartsearch",
    ]

    static func scan() -> [LaunchItem] {
        let loaded = loadedLabels()
        let disabledUser = disabledLabels("gui/\(uid)")
        let disabledSystem = disabledLabels("system")
        var items: [LaunchItem] = []
        var signatureCache: [String: (Bool, String?)] = [:]

        let dirs: [(URL, LaunchDomain)] = [
            (FS.library.appendingPathComponent("LaunchAgents"), .userAgent),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .globalAgent),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .daemon),
        ]
        for (dir, domain) in dirs {
            for f in FS.children(dir) where f.pathExtension == "plist" {
                guard let dict = NSDictionary(contentsOf: f) as? [String: Any] else { continue }
                let label = dict["Label"] as? String ?? f.deletingPathExtension().lastPathComponent
                let args = dict["ProgramArguments"] as? [String] ?? []
                var program = dict["Program"] as? String ?? args.first
                var reasons: [String] = []
                var status = TrustStatus.signed
                var signer: String?

                if let p = program, interpreters.contains(p), args.count > 1,
                   let script = args.dropFirst().first(where: { $0.hasPrefix("/") }) {
                    program = script
                    reasons.append("Script lancé via \(URL(fileURLWithPath: p).lastPathComponent)")
                }

                if let p = program {
                    if !FS.fm.fileExists(atPath: p) {
                        status = .missing
                        reasons.append("L'exécutable n'existe plus (reste d'une app désinstallée)")
                    } else {
                        let sig = signatureCache[p] ?? signature(of: p)
                        signatureCache[p] = sig
                        signer = sig.1
                        if !sig.0 {
                            status = .unsigned
                            reasons.append("Exécutable non signé par un développeur identifié")
                        } else if let s = sig.1, s.contains("Software Signing") {
                            status = .apple
                        }
                    }
                    let lower = p.lowercased()
                    if lower.hasPrefix("/tmp/") || lower.hasPrefix("/private/tmp/") || lower.hasPrefix("/users/shared/")
                        || lower.hasPrefix("/private/var/folders/") {
                        status = .suspicious
                        reasons.append("Exécutable situé dans un dossier temporaire ou partagé")
                    }
                    if p.split(separator: "/").contains(where: { $0.hasPrefix(".") }) {
                        status = .suspicious
                        reasons.append("Exécutable caché dans un dossier invisible")
                    }
                } else {
                    reasons.append("Aucun programme défini")
                }

                let haystack = (label + " " + (program ?? "") + " " + f.lastPathComponent).lowercased()
                if badPatterns.contains(where: { haystack.contains($0) }) {
                    status = .suspicious
                    reasons.append("Nom associé à un logiciel publicitaire connu")
                }

                let disabled = (domain == .daemon ? disabledSystem : disabledUser).contains(label)
                    || (dict["Disabled"] as? Bool == true)
                items.append(LaunchItem(plist: f, label: label, program: program, domain: domain,
                                        signer: signer, status: status, reasons: reasons,
                                        disabled: disabled, loaded: loaded.contains(label)))
            }
        }
        return items.sorted {
            $0.status.rawValue != $1.status.rawValue ? $0.status.rawValue < $1.status.rawValue
                : $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending
        }
    }

    static func signature(of path: String) -> (Bool, String?) {
        let r = Shell.run("/usr/bin/codesign", ["-dv", "--verbose=2", path])
        if !r.ok { return (false, nil) }
        if r.err.contains("Signature=adhoc") { return (false, "Signature ad hoc") }
        let auth = r.err.split(separator: "\n").first { $0.hasPrefix("Authority=") }
            .map { String($0.dropFirst("Authority=".count)) }
        return (true, auth)
    }

    static func loadedLabels() -> Set<String> {
        let r = Shell.run("/bin/launchctl", ["list"])
        var set = Set<String>()
        for line in r.out.split(separator: "\n").dropFirst() {
            let parts = line.split(separator: "\t")
            if parts.count >= 3 { set.insert(String(parts[2])) }
        }
        return set
    }

    static func disabledLabels(_ domain: String) -> Set<String> {
        let r = Shell.run("/bin/launchctl", ["print-disabled", domain])
        var set = Set<String>()
        for line in r.out.split(separator: "\n") where line.contains("=> disabled") || line.contains("=> true") {
            let parts = line.split(separator: "\"")
            if parts.count >= 2 { set.insert(String(parts[1])) }
        }
        return set
    }

    static func setEnabled(_ item: LaunchItem, enabled: Bool) -> ShellResult {
        let path = FS.shellQuote(item.plist.path)
        switch item.domain {
        case .userAgent, .globalAgent:
            let target = FS.shellQuote("gui/\(uid)/\(item.label)")
            if enabled {
                return Shell.sh("launchctl enable \(target); launchctl bootstrap gui/\(uid) \(path) 2>/dev/null; true")
            }
            return Shell.sh("launchctl bootout gui/\(uid) \(path) 2>/dev/null; launchctl disable \(target)")
        case .daemon:
            let target = FS.shellQuote("system/\(item.label)")
            if enabled {
                return Shell.admin("launchctl enable \(target); launchctl bootstrap system \(path) 2>/dev/null; true")
            }
            return Shell.admin("launchctl bootout system \(path) 2>/dev/null; launchctl disable \(target)")
        }
    }

    /// Unloads the job and moves its plist to the Trash.
    static func remove(_ item: LaunchItem) -> ShellResult {
        let path = FS.shellQuote(item.plist.path)
        switch item.domain {
        case .userAgent:
            Shell.sh("launchctl bootout gui/\(uid) \(path) 2>/dev/null")
            do {
                try FS.fm.trashItem(at: item.plist, resultingItemURL: nil)
                return ShellResult(status: 0, out: "", err: "")
            } catch {
                return ShellResult(status: 1, out: "", err: error.localizedDescription)
            }
        case .globalAgent, .daemon:
            let trash = FS.shellQuote(FS.home.appendingPathComponent(".Trash").path + "/")
            let domain = item.domain == .daemon ? "system" : "gui/\(uid)"
            return Shell.admin("launchctl bootout \(domain) \(path) 2>/dev/null; mv -f \(path) \(trash)")
        }
    }
}

// MARK: - Login items

struct LoginItem: Identifiable {
    var id: String { name + path }
    let name: String
    let path: String
}

enum LoginItems {
    static func list() -> (items: [LoginItem], error: String?) {
        let script = """
        set out to ""
        tell application "System Events"
            repeat with li in every login item
                set out to out & (name of li) & tab & (path of li) & linefeed
            end repeat
        end tell
        return out
        """
        let r = Shell.osascript(script)
        if !r.ok { return ([], r.err.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let items = r.out.split(separator: "\n").compactMap { line -> LoginItem? in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard let name = parts.first, !name.isEmpty else { return nil }
            return LoginItem(name: String(name), path: parts.count > 1 ? String(parts[1]) : "")
        }
        return (items, nil)
    }

    static func remove(_ item: LoginItem) -> ShellResult {
        Shell.osascript("tell application \"System Events\" to delete login item \(FS.appleScriptString(item.name))")
    }

    static func add(_ url: URL) -> ShellResult {
        Shell.osascript("tell application \"System Events\" to make login item at end with properties {path:\(FS.appleScriptString(url.path)), hidden:false}")
    }
}

// MARK: - Processes

struct ProcInfo: Identifiable {
    let id: Int32
    let name: String
    let cpu: Double
    let memKB: Int64
    let user: String
}

enum ProcessLister {
    static func list() -> [ProcInfo] {
        let r = Shell.run("/bin/ps", ["-axco", "pid=,pcpu=,rss=,user=,comm="])
        return r.out.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard parts.count == 5, let pid = Int32(parts[0]) else { return nil }
            // Same figure as Activity Monitor when readable, RSS otherwise.
            let mem = Memory.footprint(pid: pid).map { Int64($0 / 1024) } ?? (Int64(parts[2]) ?? 0)
            return ProcInfo(id: pid, name: String(parts[4]),
                            cpu: Double(parts[1].replacingOccurrences(of: ",", with: ".")) ?? 0,
                            memKB: mem, user: String(parts[3]))
        }
    }

    static func terminate(_ pid: Int32, force: Bool) -> Bool {
        if let app = NSRunningApplication(processIdentifier: pid), !force {
            return app.terminate()
        }
        return kill(pid, force ? SIGKILL : SIGTERM) == 0
    }
}

// MARK: - Maintenance

struct MaintenanceTask: Identifiable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    let admin: Bool
    let command: String
}

enum Maintenance {
    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    static let tasks: [MaintenanceTask] = [
        MaintenanceTask(id: "ram", title: "Libérer la mémoire vive", detail: "Purge les caches disque inactifs pour rendre de la RAM disponible.",
                        icon: "memorychip.fill", admin: true, command: "/usr/sbin/purge"),
        MaintenanceTask(id: "dns", title: "Vider le cache DNS", detail: "Corrige les sites qui ne se chargent plus ou pointent vers une mauvaise adresse.",
                        icon: "network", admin: true, command: "dscacheutil -flushcache; killall -HUP mDNSResponder"),
        MaintenanceTask(id: "spotlight", title: "Réindexer Spotlight", detail: "Reconstruit l'index de recherche si Spotlight est lent ou incomplet.",
                        icon: "magnifyingglass", admin: true, command: "mdutil -E /"),
        MaintenanceTask(id: "snapshots", title: "Alléger les instantanés Time Machine", detail: "Supprime les instantanés locaux pour récupérer de l'espace purgeable.",
                        icon: "clock.arrow.2.circlepath", admin: true, command: "tmutil thinlocalsnapshots / 999999999999 4"),
        MaintenanceTask(id: "launchservices", title: "Reconstruire Launch Services", detail: "Corrige les doublons dans « Ouvrir avec » et les associations de fichiers.",
                        icon: "arrow.triangle.2.circlepath", admin: false,
                        command: "\(lsregister) -kill -r -domain local -domain system -domain user"),
        MaintenanceTask(id: "fonts", title: "Vider les caches de polices", detail: "Résout les polices corrompues ou mal affichées.",
                        icon: "textformat", admin: false, command: "atsutil databases -removeUser"),
        MaintenanceTask(id: "quicklook", title: "Réinitialiser Coup d'œil", detail: "Vide le cache des aperçus et recharge les modules Quick Look.",
                        icon: "eye.fill", admin: false, command: "qlmanage -r cache; qlmanage -r"),
        MaintenanceTask(id: "disk", title: "Vérifier le disque de démarrage", detail: "Contrôle l'intégrité du système de fichiers (lecture seule).",
                        icon: "internaldrive.fill", admin: false, command: "diskutil verifyVolume /"),
        MaintenanceTask(id: "ui", title: "Relancer le Dock et le Finder", detail: "Rafraîchit l'interface si elle est figée ou se comporte mal.",
                        icon: "dock.rectangle", admin: false, command: "killall Dock; killall Finder"),
    ]

    /// Runs tasks; all admin tasks are grouped so the password is requested once.
    static func run(_ selected: [MaintenanceTask]) -> [String: ShellResult] {
        var results: [String: ShellResult] = [:]
        let adminTasks = selected.filter(\.admin)
        if !adminTasks.isEmpty {
            // Each task writes a marker so we can report per-task status from a single prompt.
            let script = adminTasks.map { "( \($0.command) ) >/dev/null 2>&1 && echo OK:\($0.id) || echo KO:\($0.id)" }
                .joined(separator: "; ")
            let r = Shell.admin(script)
            for t in adminTasks {
                if r.out.contains("OK:\(t.id)") {
                    results[t.id] = ShellResult(status: 0, out: "", err: "")
                } else {
                    results[t.id] = ShellResult(status: 1, out: "", err: r.ok ? "La commande a échoué" : r.err)
                }
            }
        }
        for t in selected where !t.admin {
            results[t.id] = Shell.sh(t.command)
        }
        return results
    }
}
