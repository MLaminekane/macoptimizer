import Foundation
import AppKit

// MARK: - Junk

struct JunkSpec {
    let id: String
    let title: String
    let icon: String
    let detail: String
    let mode: RemovalMode
    let preselect: Bool
    let find: () -> [CleanItem]

    func category() -> CleanCategory {
        var cat = CleanCategory(id: id, title: title, icon: icon, detail: detail, mode: mode,
                                items: find(), preselect: preselect)
        if id == "trash", !FS.canList(FS.home.appendingPathComponent(".Trash")) {
            cat.note = "Accès refusé : accordez l'accès complet au disque pour analyser la corbeille."
        }
        if id == "mail", !FS.hasFullDiskAccess {
            cat.note = "L'accès complet au disque est nécessaire pour lire les pièces jointes de Mail."
        }
        return cat
    }
}

enum JunkScanner {
    static let cacheExclusions: Set<String> = [
        "CloudKit", "com.apple.bird", "com.apple.akd", "FamilyCircle", "com.apple.containermanagerd",
        "com.apple.HomeKit", "com.apple.ap.adprivacyd", "GeoServices", "com.apple.homed",
        "com.apple.nsurlsessiond", "com.apple.Safari.SafeBrowsing", "com.macoptimizer.app",
    ]

    static func children(of dir: URL, excluding: Set<String> = [], minSize: Int64 = 4096) -> [CleanItem] {
        FS.children(dir).compactMap { u -> CleanItem? in
            let n = u.lastPathComponent
            if excluding.contains(n) || n == ".DS_Store" || n == ".localized" { return nil }
            let s = FS.size(u)
            return s >= minSize ? CleanItem(url: u, size: s, date: FS.modDate(u)) : nil
        }
        .sorted { $0.size > $1.size }
    }

    static func existing(_ paths: [String]) -> [CleanItem] {
        paths.compactMap { p -> CleanItem? in
            let u = FS.home.appendingPathComponent(p)
            guard FS.exists(u) else { return nil }
            let s = FS.size(u)
            return s > 0 ? CleanItem(url: u, size: s, label: FS.tilde(u.path)) : nil
        }
        .sorted { $0.size > $1.size }
    }

    static let specs: [JunkSpec] = [
        JunkSpec(id: "caches", title: "Caches utilisateur", icon: "archivebox.fill",
                 detail: "Fichiers temporaires créés par les applications. Ils sont recréés automatiquement si besoin.",
                 mode: .deleteContents, preselect: true) {
            children(of: FS.library.appendingPathComponent("Caches"), excluding: cacheExclusions)
        },
        JunkSpec(id: "logs", title: "Journaux utilisateur", icon: "doc.text.fill",
                 detail: "Journaux d'activité et rapports de plantage des applications.",
                 mode: .deleteContents, preselect: true) {
            children(of: FS.library.appendingPathComponent("Logs"))
        },
        JunkSpec(id: "xcode", title: "Données Xcode", icon: "hammer.fill",
                 detail: "DerivedData, caches du simulateur et supports d'appareils : tout est régénéré par Xcode.",
                 mode: .deleteContents, preselect: true) {
            existing([
                "Library/Developer/Xcode/DerivedData",
                "Library/Developer/CoreSimulator/Caches",
                "Library/Developer/Xcode/iOS DeviceSupport",
                "Library/Developer/Xcode/watchOS DeviceSupport",
                "Library/Developer/Xcode/tvOS DeviceSupport",
            ])
        },
        JunkSpec(id: "dev", title: "Caches de développement", icon: "terminal.fill",
                 detail: "npm, Yarn, pnpm, Gradle, Cargo et le contenu de ~/.cache. Attention aux modèles d'IA, longs à retélécharger.",
                 mode: .deleteContents, preselect: false) {
            let dotCache = FS.children(FS.home.appendingPathComponent(".cache"))
                .filter { !$0.lastPathComponent.hasPrefix(".") }
                .map { ".cache/" + $0.lastPathComponent }
            return existing([".npm/_cacache", ".gradle/caches", ".cargo/registry/cache",
                             ".yarn/berry/cache", "Library/pnpm/store", ".bun/install/cache", "go/pkg/mod/cache"] + dotCache)
        },
        JunkSpec(id: "broken", title: "Téléchargements incomplets", icon: "arrow.down.circle.dotted",
                 detail: "Fichiers .crdownload, .part et .download abandonnés dans Téléchargements.",
                 mode: .delete, preselect: true) {
            let exts: Set<String> = ["crdownload", "part", "download", "partial", "opdownload"]
            return FS.children(FS.home.appendingPathComponent("Downloads"))
                .filter { exts.contains($0.pathExtension.lowercased()) }
                .map { CleanItem(url: $0, size: FS.size($0), date: FS.modDate($0)) }
        },
        JunkSpec(id: "ios", title: "Mises à jour iOS téléchargées", icon: "iphone.gen3",
                 detail: "Anciens fichiers de restauration .ipsw d'iPhone et d'iPad.",
                 mode: .delete, preselect: true) {
            existing(["Library/iTunes/iPhone Software Updates", "Library/iTunes/iPad Software Updates"])
        },
        JunkSpec(id: "backups", title: "Sauvegardes d'appareils iOS", icon: "externaldrive.fill.badge.timemachine",
                 detail: "Sauvegardes locales d'iPhone/iPad. Ne supprimez que celles dont vous n'avez plus besoin.",
                 mode: .trash, preselect: false) {
            children(of: FS.library.appendingPathComponent("Application Support/MobileSync/Backup"))
        },
        JunkSpec(id: "mail", title: "Pièces jointes Mail", icon: "paperclip",
                 detail: "Pièces jointes ouvertes depuis Mail. Elles restent disponibles sur le serveur de messagerie.",
                 mode: .delete, preselect: false) {
            children(of: FS.library.appendingPathComponent("Containers/com.apple.mail/Data/Library/Mail Downloads"))
        },
        JunkSpec(id: "trash", title: "Corbeille", icon: "trash.fill",
                 detail: "Éléments déjà placés dans la corbeille. Ils seront supprimés définitivement.",
                 mode: .delete, preselect: true) {
            children(of: FS.home.appendingPathComponent(".Trash"), minSize: 0)
        },
    ]
}

// MARK: - Privacy

enum PrivacyScanner {
    struct Browser {
        let name: String
        let bundleIds: [String]
        let root: String  // relative to ~/Library/Application Support
    }

    static let chromium: [Browser] = [
        Browser(name: "Chrome", bundleIds: ["com.google.Chrome"], root: "Google/Chrome"),
        Browser(name: "Brave", bundleIds: ["com.brave.Browser"], root: "BraveSoftware/Brave-Browser"),
        Browser(name: "Edge", bundleIds: ["com.microsoft.edgemac"], root: "Microsoft Edge"),
        Browser(name: "Arc", bundleIds: ["company.thebrowser.Browser"], root: "Arc/User Data"),
        Browser(name: "Vivaldi", bundleIds: ["com.vivaldi.Vivaldi"], root: "Vivaldi"),
        Browser(name: "Opera", bundleIds: ["com.operasoftware.Opera"], root: "com.operasoftware.Opera"),
    ]

    static let browserBundleIds: [String: String] = {
        var d = ["com.apple.Safari": "Safari", "org.mozilla.firefox": "Firefox"]
        for b in chromium { for id in b.bundleIds { d[id] = b.name } }
        return d
    }()

    static func runningBrowsers() -> [String] {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return browserBundleIds.filter { running.contains($0.key) }.map(\.value).sorted()
    }

    private static func files(_ urls: [URL], labelBase: URL? = nil) -> [CleanItem] {
        urls.filter { FS.exists($0) }.map { u in
            var label = u.lastPathComponent
            if let base = labelBase, u.path.hasPrefix(base.path) {
                label = String(u.path.dropFirst(base.path.count + 1))
            }
            return CleanItem(url: u, size: FS.size(u), label: label, date: FS.modDate(u))
        }
    }

    static func scan() -> [CleanCategory] {
        var cats: [CleanCategory] = []
        let lib = FS.library
        let appSupport = lib.appendingPathComponent("Application Support")

        // Safari
        let safari = lib.appendingPathComponent("Safari")
        let safariHistory = files(["History.db", "History.db-wal", "History.db-shm", "History.db-lock",
                                   "LastSession.plist", "RecentlyClosedTabs.plist"]
            .map { safari.appendingPathComponent($0) }, labelBase: safari)
        if !safariHistory.isEmpty {
            cats.append(CleanCategory(id: "safari-history", title: "Historique Safari", icon: "safari.fill",
                                      detail: "Sites visités et sessions récentes. Quittez Safari avant le nettoyage.",
                                      mode: .delete, items: safariHistory, preselect: false))
        }
        let safariCookies = files([
            lib.appendingPathComponent("Cookies/Cookies.binarycookies"),
            lib.appendingPathComponent("Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies"),
        ])
        if !safariCookies.isEmpty {
            cats.append(CleanCategory(id: "safari-cookies", title: "Cookies Safari", icon: "safari",
                                      detail: "Cookies de suivi et de session (vous serez déconnecté des sites).",
                                      mode: .delete, items: safariCookies, preselect: false))
        }

        // Chromium family
        for b in chromium {
            let root = appSupport.appendingPathComponent(b.root)
            guard FS.exists(root) else { continue }
            let profiles = FS.children(root).filter {
                let n = $0.lastPathComponent
                return n == "Default" || n.hasPrefix("Profile ")
            }
            var history: [URL] = [], cookies: [URL] = []
            for p in profiles {
                history += ["History", "History-journal", "Visited Links", "Top Sites", "Top Sites-journal",
                            "Shortcuts", "Shortcuts-journal"].map { p.appendingPathComponent($0) }
                cookies += ["Cookies", "Cookies-journal", "Network/Cookies", "Network/Cookies-journal"]
                    .map { p.appendingPathComponent($0) }
            }
            let h = files(history, labelBase: root), c = files(cookies, labelBase: root)
            if !h.isEmpty {
                cats.append(CleanCategory(id: "\(b.name)-history", title: "Historique \(b.name)",
                                          icon: "globe", detail: "Historique de navigation et sites fréquents (les favoris sont conservés). Quittez \(b.name) avant.",
                                          mode: .delete, items: h, preselect: false))
            }
            if !c.isEmpty {
                cats.append(CleanCategory(id: "\(b.name)-cookies", title: "Cookies \(b.name)",
                                          icon: "globe.badge.chevron.backward", detail: "Cookies de tous les profils (vous serez déconnecté des sites).",
                                          mode: .delete, items: c, preselect: false))
            }
        }

        // Firefox
        let ffProfiles = FS.children(appSupport.appendingPathComponent("Firefox/Profiles"))
        let ffFiles = ffProfiles.flatMap { p in
            ["cookies.sqlite", "cookies.sqlite-wal", "formhistory.sqlite", "sessionstore.jsonlz4"]
                .map { p.appendingPathComponent($0) }
        }
        let ff = files(ffFiles, labelBase: appSupport.appendingPathComponent("Firefox/Profiles"))
        if !ff.isEmpty {
            cats.append(CleanCategory(id: "firefox", title: "Cookies & formulaires Firefox", icon: "flame.fill",
                                      detail: "Cookies, historique des formulaires et session. L'historique et les favoris sont conservés.",
                                      mode: .delete, items: ff, preselect: false))
        }

        // Recent items
        let sfl = appSupport.appendingPathComponent("com.apple.sharedfilelist")
        let recents = FS.children(sfl).filter {
            let n = $0.lastPathComponent
            return n.contains("RecentDocuments") || n.contains("RecentApplications") || n.contains("RecentServers")
                || n.contains("RecentHosts")
        } + FS.children(sfl.appendingPathComponent("com.apple.LSSharedFileList.ApplicationRecentDocuments"))
        let rec = files(recents, labelBase: sfl)
        if !rec.isEmpty {
            cats.append(CleanCategory(id: "recents", title: "Éléments récents", icon: "clock.arrow.circlepath",
                                      detail: "Listes des documents, apps et serveurs récemment ouverts.",
                                      mode: .delete, items: rec, preselect: false))
        }

        // Quarantine (download history)
        let q = files([lib.appendingPathComponent("Preferences/com.apple.LaunchServices.QuarantineEventsV2")])
        if !q.isEmpty {
            cats.append(CleanCategory(id: "quarantine", title: "Historique des téléchargements", icon: "arrow.down.doc.fill",
                                      detail: "macOS conserve la trace de chaque fichier téléchargé, avec sa provenance.",
                                      mode: .delete, items: q, preselect: false))
        }

        // Shell history
        let sh = files([".zsh_history", ".bash_history", ".python_history", ".node_repl_history", ".lesshst"]
            .map { FS.home.appendingPathComponent($0) })
        if !sh.isEmpty {
            cats.append(CleanCategory(id: "shell", title: "Historique du terminal", icon: "terminal",
                                      detail: "Commandes saisies dans le terminal et les interpréteurs.",
                                      mode: .delete, items: sh, preselect: false))
        }
        return cats
    }
}

// MARK: - System security status

struct SecurityCheck: Identifiable {
    let id: String
    let title: String
    let ok: Bool?
    let detail: String
    let fixTitle: String?
    let fixURL: String?
}

enum SecurityScanner {
    static func run() -> [SecurityCheck] {
        var out: [SecurityCheck] = []

        let gk = Shell.run("/usr/sbin/spctl", ["--status"]).combined
        out.append(SecurityCheck(id: "gatekeeper", title: "Gatekeeper", ok: gk.contains("enabled"),
                                 detail: gk.contains("enabled") ? "Seules les apps vérifiées peuvent s'ouvrir." : "Gatekeeper est désactivé : n'importe quelle app peut s'exécuter.",
                                 fixTitle: "Réglages", fixURL: "x-apple.systempreferences:com.apple.preference.security?General"))

        let sip = Shell.run("/usr/bin/csrutil", ["status"]).combined
        let sipOn = sip.contains("enabled")
        out.append(SecurityCheck(id: "sip", title: "Protection de l'intégrité du système (SIP)", ok: sipOn,
                                 detail: sipOn ? "Les fichiers système sont protégés." : "SIP est désactivé (réactivation depuis le mode de récupération).",
                                 fixTitle: nil, fixURL: nil))

        let fv = Shell.run("/usr/bin/fdesetup", ["status"]).combined
        let fvOn = fv.contains("On")
        out.append(SecurityCheck(id: "filevault", title: "FileVault", ok: fvOn,
                                 detail: fvOn ? "Le disque est chiffré." : "Le disque n'est pas chiffré : vos données sont lisibles en cas de vol.",
                                 fixTitle: "Activer", fixURL: "x-apple.systempreferences:com.apple.preference.security?FDE"))

        let fw = Shell.run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]).combined
        let fwOn = fw.contains("enabled") || fw.contains("State = 1") || fw.contains("State = 2")
        out.append(SecurityCheck(id: "firewall", title: "Coupe-feu", ok: fwOn,
                                 detail: fwOn ? "Les connexions entrantes sont filtrées." : "Le coupe-feu est désactivé.",
                                 fixTitle: "Activer", fixURL: "x-apple.systempreferences:com.apple.Network-Settings.extension?Firewall"))

        let au = Shell.run("/usr/bin/defaults", ["read", "/Library/Preferences/com.apple.SoftwareUpdate", "AutomaticCheckEnabled"])
        let auOn = !au.ok || au.out.trimmingCharacters(in: .whitespacesAndNewlines) != "0"
        out.append(SecurityCheck(id: "updates", title: "Mises à jour automatiques", ok: auOn,
                                 detail: auOn ? "macOS recherche les mises à jour automatiquement." : "La recherche automatique de mises à jour est désactivée.",
                                 fixTitle: "Réglages", fixURL: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension"))

        let xp = NSDictionary(contentsOfFile: "/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist")
        let xpVersion = xp?["CFBundleShortVersionString"] as? String
        out.append(SecurityCheck(id: "xprotect", title: "XProtect (antimalware Apple)", ok: xpVersion != nil,
                                 detail: xpVersion.map { "Définitions version \($0)." } ?? "XProtect introuvable.",
                                 fixTitle: nil, fixURL: nil))

        let fda = FS.hasFullDiskAccess
        out.append(SecurityCheck(id: "fda", title: "Accès complet au disque pour MacOptimizer", ok: fda,
                                 detail: fda ? "Analyse complète possible." : "Sans cet accès, certaines zones (Mail, Safari, Corbeille) ne peuvent pas être analysées.",
                                 fixTitle: "Autoriser", fixURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"))
        if !fda { FS.registerForFullDiskAccess() }
        return out
    }
}
