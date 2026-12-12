import Foundation
import AppKit
import UserNotifications

/// Background maintenance: a launchd agent runs the app binary with `--agent`
/// every hour. It warns when the disk is nearly full and, at the chosen
/// interval, empties caches and logs rated "Sûr". It never asks for a password.
enum AutoClean {
    static let label = "com.macoptimizer.agent"
    static var plistURL: URL { FS.home.appendingPathComponent("Library/LaunchAgents/\(label).plist") }

    private static let d = UserDefaults.standard
    enum Key {
        static let clean = "auto.cleanEnabled"
        static let days = "auto.cleanDays"
        static let alert = "auto.lowDiskEnabled"
        static let threshold = "auto.lowDiskGB"
        static let lastClean = "auto.lastClean"
        static let lastFreed = "auto.lastFreed"
        static let lastAlert = "auto.lastLowDiskAlert"
    }

    static var cleanEnabled: Bool { d.bool(forKey: Key.clean) }
    static var alertEnabled: Bool { d.bool(forKey: Key.alert) }
    static var intervalDays: Int { max(1, d.integer(forKey: Key.days) == 0 ? 7 : d.integer(forKey: Key.days)) }
    static var thresholdGB: Int { d.integer(forKey: Key.threshold) == 0 ? 20 : d.integer(forKey: Key.threshold) }
    static var lastClean: Date? { d.object(forKey: Key.lastClean) as? Date }
    static var lastFreed: Int64 { Int64(d.integer(forKey: Key.lastFreed)) }

    static var freeSpace: Int64 {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    // MARK: Agent installation

    static var agentInstalled: Bool { FS.exists(plistURL) }

    /// Installs the agent when a feature is on, removes it when both are off.
    @discardableResult
    static func syncAgent() -> Bool {
        let uid = getuid()
        if !cleanEnabled && !alertEnabled {
            Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)/\(label)"])
            try? FS.fm.removeItem(at: plistURL)
            return true
        }
        guard let exe = Bundle.main.executablePath else { return false }
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [exe, "--agent"],
            "StartInterval": 3600,
            "RunAtLoad": true,
            "ProcessType": "Background",
            "LowPriorityIO": true,
            "Nice": 10,
        ]
        try? FS.fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
              (try? data.write(to: plistURL)) != nil else { return false }
        Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)/\(label)"])
        return Shell.run("/bin/launchctl", ["bootstrap", "gui/\(uid)", plistURL.path]).ok
    }

    static func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // MARK: Agent run

    /// Entry point of `--agent`: quick, silent unless there is something to say.
    static func runAgent() {
        let now = Date()
        if alertEnabled {
            let free = freeSpace
            let limit = Int64(thresholdGB) * 1_000_000_000
            if free > 0 && free < limit {
                let last = d.object(forKey: Key.lastAlert) as? Date
                if last == nil || now.timeIntervalSince(last!) > 86_400 {
                    notify("Espace disque faible",
                           "Il reste \(Fmt.bytes(free)) sur votre Mac (seuil : \(thresholdGB) Go). Ouvrez MacOptimizer pour faire de la place.")
                    d.set(now, forKey: Key.lastAlert)
                }
            } else if free > limit + limit / 10 {
                d.removeObject(forKey: Key.lastAlert)
            }
        }
        if cleanEnabled, now.timeIntervalSince(lastClean ?? .distantPast) >= Double(intervalDays) * 86_400 - 600 {
            let r = cleanSafe()
            record(r)
            if r.freed > 50_000_000 {
                notify("Nettoyage automatique terminé", "\(Fmt.bytes(r.freed)) libérés (caches et journaux sans risque).")
            }
        }
    }

    static func record(_ r: Remover.Result) {
        d.set(Date(), forKey: Key.lastClean)
        d.set(Int(r.freed), forKey: Key.lastFreed)
        MainActor.assumeIsolated {
            ActivityLog.shared.add("Automatique", "Nettoyage planifié : \(r.removed) élément(s) vidé(s)", bytes: r.freed)
        }
    }

    /// Caches and logs rated "Sûr", skipping apps that are running right now.
    static func cleanSafe() -> Remover.Result {
        let running = NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() }
            + NSWorkspace.shared.runningApplications.compactMap { $0.localizedName?.lowercased() }
        let own = (Bundle.main.bundleIdentifier ?? "com.macoptimizer.app").lowercased()
        var total = Remover.Result()
        for spec in JunkScanner.specs where spec.id == "caches" || spec.id == "logs" {
            let cat = spec.category()
            let items = cat.items.filter { item in
                let n = item.url.lastPathComponent.lowercased()
                return item.risk == .safe && n != own && !running.contains { !$0.isEmpty && (n == $0 || n.hasPrefix($0 + ".")) }
            }
            let r = Remover.remove(items, mode: cat.mode, privileged: false)
            total.freed += r.freed
            total.removed += r.removed
            total.failed += r.failed
        }
        return total
    }

    static func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        let sem = DispatchSemaphore(value: 0)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)) { error in
            if error != nil {
                // Notifications not allowed for the app: fall back to a script notification.
                Shell.osascript("display notification \(FS.appleScriptString(body)) with title \(FS.appleScriptString(title))")
            }
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 5)
    }
}
