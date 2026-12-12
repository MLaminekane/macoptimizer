import Foundation
import AppKit
import LocalAuthentication

/// Root operations, authenticated with Touch ID through sudo + pam_tid
/// (Apple's supported `/etc/pam.d/sudo_local`), with a password fallback.
enum Privileged {
    static let pamFile = "/etc/pam.d/sudo_local"
    static let pamLine = "auth       sufficient     pam_tid.so"

    static var touchIDAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    static var touchIDEnabled: Bool {
        guard let s = try? String(contentsOfFile: pamFile, encoding: .utf8) else { return false }
        return s.split(separator: "\n").contains { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return !t.hasPrefix("#") && t.contains("pam_tid.so")
        }
    }

    /// One-time setup (asks for the password once).
    static func setTouchID(enabled: Bool) -> ShellResult {
        let existing = (try? String(contentsOfFile: pamFile, encoding: .utf8)) ?? ""
        var lines = existing.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            .filter { !$0.contains("pam_tid.so") }
        while lines.last?.isEmpty == true { lines.removeLast() }
        if lines.isEmpty { lines = ["# sudo_local: local config file which survives system update and is included for sudo"] }
        if enabled {
            // pam_tid must come first to be tried before anything else.
            let insertAt = lines.firstIndex { !$0.hasPrefix("#") } ?? lines.count
            lines.insert(pamLine, at: insertAt)
        }
        let content = lines.joined(separator: "\n") + "\n"
        let tmp = FS.home.appendingPathComponent(".macoptimizer_sudo_local")
        do { try content.write(to: tmp, atomically: true, encoding: .utf8) } catch {
            return ShellResult(status: 1, out: "", err: error.localizedDescription)
        }
        defer { try? FS.fm.removeItem(at: tmp) }
        let cmd = "cp \(FS.shellQuote(tmp.path)) \(pamFile) && chown root:wheel \(pamFile) && chmod 444 \(pamFile)"
        return Shell.adminWithPassword(cmd)
    }

    /// Password dialog used by sudo when Touch ID is cancelled or unavailable.
    private static var askpass: String {
        let dir = FS.library.appendingPathComponent("Application Support/MacOptimizer")
        try? FS.fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("askpass.sh")
        let script = """
        #!/bin/sh
        /usr/bin/osascript -e 'text returned of (display dialog "MacOptimizer a besoin de votre mot de passe administrateur pour continuer." default answer "" with hidden answer with title "MacOptimizer" with icon caution buttons {"Annuler", "OK"} default button "OK")'
        """
        if (try? String(contentsOf: url, encoding: .utf8)) != script {
            try? script.write(to: url, atomically: true, encoding: .utf8)
            try? FS.fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        return url.path
    }

    /// Runs a command as root. Touch ID when enabled (cached ~5 min by sudo), password otherwise.
    static func run(_ cmd: String) -> ShellResult {
        if touchIDEnabled {
            return Shell.run("/usr/bin/sudo", ["-A", "/bin/sh", "-c", cmd], env: ["SUDO_ASKPASS": askpass])
        }
        return Shell.adminWithPassword(cmd)
    }

    // MARK: Privileged file removal

    static func isSafe(_ path: String) -> Bool {
        let p = (path as NSString).standardizingPath
        let forbidden: Set<String> = [
            "/", "/System", "/Library", "/Applications", "/Users", "/usr", "/bin", "/sbin", "/private",
            "/var", "/etc", "/opt", "/Volumes", FS.home.path, FS.library.path,
            FS.library.appendingPathComponent("Caches").path, FS.library.appendingPathComponent("Logs").path,
        ]
        if forbidden.contains(p) { return false }
        for prefix in ["/System/", "/bin/", "/sbin/", "/private/etc/", "/private/var/db/"] where p.hasPrefix(prefix) { return false }
        if p.hasPrefix("/usr/") && !p.hasPrefix("/usr/local/") { return false }
        return p.split(separator: "/").count >= 2
    }

    /// Removes items as root in a single authentication. Returns the ids that succeeded.
    static func remove(_ items: [CleanItem], mode: RemovalMode) -> Set<String> {
        let trash = FS.home.appendingPathComponent(".Trash")
        let uid = getuid(), gid = getgid()
        var lines: [String] = []
        var indexed: [Int: CleanItem] = [:]
        var usedNames = Set<String>()
        for (i, it) in items.enumerated() where isSafe(it.url.path) {
            let src = FS.shellQuote(it.url.path)
            let cmd: String
            switch mode {
            case .trash:
                var name = it.url.lastPathComponent
                if FS.exists(trash.appendingPathComponent(name)) || usedNames.contains(name) {
                    let base = it.url.deletingPathExtension().lastPathComponent, ext = it.url.pathExtension
                    name = "\(base) \(Int(Date().timeIntervalSince1970))-\(i)" + (ext.isEmpty ? "" : ".\(ext)")
                }
                usedNames.insert(name)
                let dest = FS.shellQuote(trash.appendingPathComponent(name).path)
                cmd = "mv -f \(src) \(dest) && chown -R \(uid):\(gid) \(dest)"
            case .delete:
                cmd = "rm -rf \(src)"
            case .deleteContents:
                cmd = "find \(src) -mindepth 1 -maxdepth 1 -exec rm -rf {} +"
            }
            lines.append("( \(cmd) ) 2>/dev/null && echo OK:\(i)")
            indexed[i] = it
        }
        guard !lines.isEmpty else { return [] }
        let r = run(lines.joined(separator: "; "))
        var ok = Set<String>()
        for line in r.out.split(separator: "\n") where line.hasPrefix("OK:") {
            if let i = Int(line.dropFirst(3)), let it = indexed[i] { ok.insert(it.id) }
        }
        return ok
    }
}
