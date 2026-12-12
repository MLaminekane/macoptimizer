import Foundation
import AppKit

// MARK: - AI models

struct AIModel: Identifiable, Hashable {
    enum Source: String, CaseIterable {
        case huggingFace = "Hugging Face"
        case ollama = "Ollama"
        case lmStudio = "LM Studio"
        case orphan = "Fichiers orphelins"

        var icon: String {
            switch self {
            case .huggingFace: "face.smiling.inverse"
            case .ollama: "hare.fill"
            case .lmStudio: "cpu.fill"
            case .orphan: "questionmark.folder.fill"
            }
        }
    }

    let id: String          // main path (model folder or manifest)
    let source: Source
    let name: String
    let detail: String      // kind / format
    let size: Int64         // freed when deleted
    let sharedSize: Int64   // files shared with other models: kept
    let lastUsed: Date?
    let paths: [String]     // everything removed for this model
    var ollamaName: String? = nil
}

enum AIModelScanner {
    private static let attrKeys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey,
                                                       .fileAllocatedSizeKey, .contentAccessDateKey, .contentModificationDateKey]

    private struct RealFile { let size: Int64; let used: Date? }

    private static func realFile(_ path: String) -> RealFile? {
        let u = URL(fileURLWithPath: path)
        guard let v = try? u.resourceValues(forKeys: attrKeys), v.isRegularFile == true else { return nil }
        return RealFile(size: Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0),
                        used: max(v.contentAccessDate ?? .distantPast, v.contentModificationDate ?? .distantPast))
    }

    static func scan() -> [AIModel] {
        huggingFace() + ollama() + lmStudio()
    }

    // MARK: Hugging Face (handles both classic per-repo blobs and shared CAS stores)

    static var hfHubs: [URL] {
        var dirs = [FS.home.appendingPathComponent(".cache/huggingface/hub")]
        let env = ProcessInfo.processInfo.environment
        if let h = env["HF_HUB_CACHE"] { dirs.append(URL(fileURLWithPath: h)) }
        if let h = env["HF_HOME"] { dirs.append(URL(fileURLWithPath: h).appendingPathComponent("hub")) }
        var seen = Set<String>()
        return dirs.filter { FS.isDir($0) && seen.insert($0.standardizedFileURL.path).inserted }
    }

    static func huggingFace() -> [AIModel] {
        var out: [AIModel] = []
        for hub in hfHubs {
            let repos = FS.children(hub).filter {
                let n = $0.lastPathComponent
                return n.hasPrefix("models--") || n.hasPrefix("datasets--") || n.hasPrefix("spaces--")
            }
            // Every real file each repo points to, through any chain of symlinks.
            var refs: [String: Set<String>] = [:]
            var files: [String: RealFile] = [:]
            var formats: [String: Set<String>] = [:]
            var ownSize: [String: Int64] = [:]
            for repo in repos {
                var set = Set<String>()
                var fmt = Set<String>()
                var own: Int64 = 0
                if let en = FS.fm.enumerator(at: repo, includingPropertiesForKeys: Array(attrKeys), options: [], errorHandler: { _, _ in true }) {
                    for case let u as URL in en {
                        let v = try? u.resourceValues(forKeys: attrKeys)
                        if v?.isSymbolicLink == true {
                            let real = u.resolvingSymlinksInPath().path
                            if !real.hasPrefix(repo.path + "/"), let f = files[real] ?? realFile(real) {
                                files[real] = f
                                set.insert(real)
                            }
                            fmt.formUnion(format(of: u.lastPathComponent))
                        } else if v?.isRegularFile == true {
                            own += Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
                            if u.path.contains("/snapshots/") { fmt.formUnion(format(of: u.lastPathComponent)) }
                        }
                    }
                }
                refs[repo.path] = set
                formats[repo.path] = fmt
                ownSize[repo.path] = own
            }
            var count: [String: Int] = [:]
            for s in refs.values { for f in s { count[f, default: 0] += 1 } }

            for repo in repos {
                let n = repo.lastPathComponent
                let kind = n.hasPrefix("datasets--") ? "Jeu de données" : n.hasPrefix("spaces--") ? "Space" : "Modèle"
                let parts = n.components(separatedBy: "--").dropFirst()
                let name = parts.joined(separator: "/")
                let set = refs[repo.path] ?? []
                let exclusive = set.filter { count[$0] == 1 }
                let shared = set.subtracting(exclusive)
                var used: Date? = nil
                for f in set { if let d = files[f]?.used, d > (used ?? .distantPast) { used = d } }
                if used == nil || used == .distantPast { used = FS.modDate(repo) }
                let fmts = (formats[repo.path] ?? []).sorted().joined(separator: ", ")
                out.append(AIModel(
                    id: repo.path, source: .huggingFace, name: name,
                    detail: fmts.isEmpty ? kind : "\(kind) · \(fmts)",
                    size: (ownSize[repo.path] ?? 0) + exclusive.reduce(0) { $0 + (files[$1]?.size ?? 0) },
                    sharedSize: shared.reduce(0) { $0 + (files[$1]?.size ?? 0) },
                    lastUsed: used,
                    paths: [repo.path] + exclusive.sorted()))
            }

            // Files in a shared store that no repo points to any more.
            let store = hub.appendingPathComponent("blobs")
            if FS.isDir(store) {
                var orphans: [String] = []
                var size: Int64 = 0
                if let en = FS.fm.enumerator(at: store, includingPropertiesForKeys: Array(attrKeys), options: [], errorHandler: { _, _ in true }) {
                    for case let u as URL in en {
                        let p = u.resolvingSymlinksInPath().path
                        guard count[p] == nil, let f = realFile(p) else { continue }
                        orphans.append(u.path)
                        size += f.size
                    }
                }
                if !orphans.isEmpty {
                    out.append(AIModel(id: store.path + "#orphans", source: .orphan, name: "Fichiers Hugging Face sans modèle",
                                       detail: "\(orphans.count) fichier(s) laissés par des téléchargements supprimés ou interrompus",
                                       size: size, sharedSize: 0, lastUsed: nil, paths: orphans))
                }
            }
        }
        return out
    }

    private static func format(of name: String) -> Set<String> {
        let l = name.lowercased()
        if l.hasSuffix(".gguf") { return ["GGUF"] }
        if l.hasSuffix(".safetensors") { return ["Safetensors"] }
        if l.hasSuffix(".onnx") { return ["ONNX"] }
        if l.hasSuffix(".mlmodel") || l.hasSuffix(".mlpackage") { return ["Core ML"] }
        if l.hasSuffix(".bin") || l.hasSuffix(".pt") || l.hasSuffix(".pth") { return ["PyTorch"] }
        if l.hasSuffix(".npz") { return ["MLX"] }
        return []
    }

    // MARK: Ollama

    static var ollamaRoot: URL {
        if let p = ProcessInfo.processInfo.environment["OLLAMA_MODELS"] { return URL(fileURLWithPath: p) }
        return FS.home.appendingPathComponent(".ollama/models")
    }

    static var ollamaCLI: String? {
        ["/usr/local/bin/ollama", "/opt/homebrew/bin/ollama", "/Applications/Ollama.app/Contents/Resources/ollama"]
            .first { FS.fm.isExecutableFile(atPath: $0) }
    }

    static func ollama() -> [AIModel] {
        let manifests = ollamaRoot.appendingPathComponent("manifests")
        guard let en = FS.fm.enumerator(at: manifests, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles], errorHandler: { _, _ in true }) else { return [] }
        struct M { let path: String; let name: String; let blobs: [String]; let cloud: Bool }
        var list: [M] = []
        for case let u as URL in en {
            guard (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let data = try? Data(contentsOf: u),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            // manifests/<host>/<namespace>/<model>/<tag>
            let rel = u.path.dropFirst(manifests.path.count + 1).split(separator: "/").map(String.init)
            guard rel.count >= 4 else { continue }
            let (host, ns, model, tag) = (rel[0], rel[1], rel[2], rel[3])
            var name = host == "registry.ollama.ai" ? (ns == "library" ? model : "\(ns)/\(model)") : "\(host)/\(ns)/\(model)"
            name += ":\(tag)"
            var digests: [String] = []
            if let c = json["config"] as? [String: Any], let d = c["digest"] as? String { digests.append(d) }
            let layers = json["layers"] as? [[String: Any]] ?? []
            for l in layers { if let d = l["digest"] as? String { digests.append(d) } }
            let blobs = digests.map { ollamaRoot.appendingPathComponent("blobs/" + $0.replacingOccurrences(of: ":", with: "-")).path }
            list.append(M(path: u.path, name: name, blobs: blobs, cloud: layers.isEmpty || tag.contains("cloud")))
        }
        var count: [String: Int] = [:]
        for m in list { for b in Set(m.blobs) { count[b, default: 0] += 1 } }
        return list.map { m in
            let uniq = Set(m.blobs)
            let exclusive = uniq.filter { count[$0] == 1 }
            var size: Int64 = 0, shared: Int64 = 0
            var used: Date? = nil
            for b in uniq {
                guard let f = realFile(b) else { continue }
                if exclusive.contains(b) { size += f.size } else { shared += f.size }
                if let d = f.used, d > (used ?? .distantPast) { used = d }
            }
            return AIModel(id: m.path, source: .ollama, name: m.name,
                           detail: m.cloud ? "Modèle cloud (rien n'est stocké en local)" : "Modèle · GGUF",
                           size: size, sharedSize: shared, lastUsed: used ?? FS.modDate(URL(fileURLWithPath: m.path)),
                           paths: [m.path] + exclusive.sorted(), ollamaName: m.name)
        }
    }

    // MARK: LM Studio

    static func lmStudio() -> [AIModel] {
        let roots = [".lmstudio/models", ".cache/lm-studio/models"].map { FS.home.appendingPathComponent($0) }
        var out: [AIModel] = []
        for root in roots where FS.isDir(root) {
            for pub in FS.children(root) where FS.isDir(pub) && !pub.lastPathComponent.hasPrefix(".") {
                for repo in FS.children(pub) where FS.isDir(repo) && !repo.lastPathComponent.hasPrefix(".") {
                    var used: Date? = nil
                    var fmt = Set<String>()
                    for f in FS.children(repo) {
                        fmt.formUnion(format(of: f.lastPathComponent))
                        if let r = realFile(f.path), let d = r.used, d > (used ?? .distantPast) { used = d }
                    }
                    let f = fmt.sorted().joined(separator: ", ")
                    out.append(AIModel(id: repo.path, source: .lmStudio, name: "\(pub.lastPathComponent)/\(repo.lastPathComponent)",
                                       detail: f.isEmpty ? "Modèle" : "Modèle · \(f)", size: FS.size(repo), sharedSize: 0,
                                       lastUsed: used ?? FS.modDate(repo), paths: [repo.path]))
                }
            }
        }
        return out
    }

    /// Deletes models; Ollama models go through `ollama rm` when the server answers.
    static func remove(_ models: [AIModel]) -> Remover.Result {
        var result = Remover.Result()
        for m in models {
            if let name = m.ollamaName, let cli = ollamaCLI, Shell.run(cli, ["rm", name]).ok {
                result.removed += 1
                result.freed += m.size
                continue
            }
            // The size is carried by the first path so totals stay right.
            let items = m.paths.enumerated().map { CleanItem(url: URL(fileURLWithPath: $1), size: $0 == 0 ? m.size : 0) }
            let r = Remover.remove(items, mode: .delete)
            result.freed += r.freed
            if r.failed.isEmpty { result.removed += 1 } else { result.failed.append(m.name) }
        }
        return result
    }
}

// MARK: - Development projects

struct DevArtifactRule {
    let name: String
    let markers: [String]       // a sibling file that proves what the folder is
    let inner: String?          // or a file inside it
    let tech: String
    let regenerate: String
    let risk: Risk
}

struct DevProject: Identifiable {
    var id: String { path }
    let path: String
    let name: String
    let lastActivity: Date?
    var artifacts: [CleanItem]
    var total: Int64 { artifacts.reduce(0) { $0 + $1.size } }
}

enum DevProjectScanner {
    static let rules: [DevArtifactRule] = [
        .init(name: "node_modules", markers: ["package.json"], inner: nil, tech: "Node.js", regenerate: "npm install", risk: .safe),
        .init(name: ".next", markers: ["package.json"], inner: nil, tech: "Next.js", regenerate: "npm run build", risk: .safe),
        .init(name: ".nuxt", markers: ["package.json"], inner: nil, tech: "Nuxt", regenerate: "npm run build", risk: .safe),
        .init(name: ".turbo", markers: ["package.json"], inner: nil, tech: "Turborepo", regenerate: "cache recréé au build", risk: .safe),
        .init(name: ".parcel-cache", markers: ["package.json"], inner: nil, tech: "Parcel", regenerate: "cache recréé au build", risk: .safe),
        .init(name: "target", markers: ["Cargo.toml"], inner: nil, tech: "Rust", regenerate: "cargo build", risk: .safe),
        .init(name: "target", markers: ["pom.xml"], inner: nil, tech: "Maven", regenerate: "mvn package", risk: .safe),
        .init(name: ".build", markers: ["Package.swift"], inner: nil, tech: "Swift", regenerate: "swift build", risk: .safe),
        .init(name: "build", markers: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"], inner: nil, tech: "Gradle", regenerate: "./gradlew build", risk: .safe),
        .init(name: "build", markers: ["pubspec.yaml"], inner: nil, tech: "Flutter", regenerate: "flutter build", risk: .safe),
        .init(name: ".gradle", markers: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"], inner: nil, tech: "Gradle", regenerate: "cache recréé au build", risk: .safe),
        .init(name: ".dart_tool", markers: ["pubspec.yaml"], inner: nil, tech: "Dart", regenerate: "flutter pub get", risk: .safe),
        .init(name: "Pods", markers: ["Podfile"], inner: nil, tech: "CocoaPods", regenerate: "pod install", risk: .safe),
        .init(name: "vendor", markers: ["composer.json"], inner: nil, tech: "PHP", regenerate: "composer install", risk: .safe),
        .init(name: ".venv", markers: [], inner: "pyvenv.cfg", tech: "Python", regenerate: "python -m venv .venv puis pip install", risk: .caution),
        .init(name: "venv", markers: [], inner: "pyvenv.cfg", tech: "Python", regenerate: "python -m venv venv puis pip install", risk: .caution),
        .init(name: "env", markers: [], inner: "pyvenv.cfg", tech: "Python", regenerate: "python -m venv env puis pip install", risk: .caution),
    ]
    private static let artifactNames = Set(rules.map(\.name))
    private static let packageExts: Set<String> = ["app", "photoslibrary", "musiclibrary", "bundle", "framework", "xcodeproj",
                                                   "xcworkspace", "playground", "tvlibrary", "imovielibrary", "fcpbundle", "logicx"]

    static func scan(root: URL, progress: ScanProgress) -> [DevProject] {
        let skip: Set<String> = [FS.library.path, FS.home.appendingPathComponent(".Trash").path]
        let buf = UnsafeMutableRawPointer.allocate(byteCount: 256 * 1024, alignment: 16)
        defer { buf.deallocate() }
        struct Found { let path: String; let project: String; let rule: DevArtifactRule }
        var found: [Found] = []

        let manifests: Set<String> = ["package.json", "Cargo.toml", "Package.swift", "pyproject.toml", "Podfile",
                                      "pom.xml", "build.gradle", "build.gradle.kts", "pubspec.yaml", "composer.json", "requirements.txt"]
        /// git: deepest enclosing repository. manifest: top-most folder with a manifest (monorepos without git).
        func walk(_ path: String, depth: Int, git: String?, manifest: String?) {
            if progress.cancelled || depth > 12 { return }
            guard let entries = autoreleasepool(invoking: { FastDir.list(path, buffer: buf, size: 256 * 1024) }) else { return }
            progress.tick(path, by: 1)
            let names = Set(entries.map(\.name))
            let isRoot = depth == 0
            let git = (!isRoot && names.contains(".git")) ? path : git
            let manifest = manifest ?? ((!isRoot && !names.isDisjoint(with: manifests)) ? path : nil)
            for e in entries where e.type == 2 {
                let child = path + "/" + e.name
                if artifactNames.contains(e.name) {
                    let match = rules.first { r in
                        r.name == e.name && (r.markers.contains { names.contains($0) } ||
                                             (r.inner.map { FS.fm.fileExists(atPath: child + "/" + $0) } ?? false))
                    }
                    if let r = match {
                        found.append(Found(path: child, project: git ?? manifest ?? path, rule: r))
                        continue
                    }
                }
                if e.name.hasPrefix(".") || skip.contains(child) { continue }
                if packageExts.contains((e.name as NSString).pathExtension.lowercased()) { continue }
                walk(child, depth: depth + 1, git: git, manifest: manifest)
            }
        }
        walk(root.path, depth: 0, git: nil, manifest: nil)

        // Sizes in parallel: node_modules folders hold tens of thousands of files.
        var sizes = [Int64](repeating: 0, count: found.count)
        sizes.withUnsafeMutableBufferPointer { out in
            let base = out.baseAddress!
            DispatchQueue.concurrentPerform(iterations: found.count) { i in
                if progress.cancelled { return }
                base[i] = FastDir.totalSize(found[i].path)
            }
        }

        var projects: [String: DevProject] = [:]
        for (i, f) in found.enumerated() where sizes[i] >= 1_000_000 {
            let last = projects[f.project]?.lastActivity ?? lastActivity(f.project)
            let inactiveDays = last.map { Int(Date().timeIntervalSince($0) / 86400) } ?? 9999
            var risk = f.rule.risk
            var note = "\(f.rule.tech) · se régénère avec « \(f.rule.regenerate) »."
            if inactiveDays < 14 {
                risk = max(risk, .caution)
                note = "Projet actif (modifié il y a \(inactiveDays) j) : il faudra relancer « \(f.rule.regenerate) » avant de continuer."
            } else if f.rule.risk == .caution {
                note = "Environnement Python : les paquets installés à la main sans requirements.txt seront perdus. Se recrée avec « \(f.rule.regenerate) »."
            }
            let item = CleanItem(url: URL(fileURLWithPath: f.path), size: sizes[i],
                                 label: "\(URL(fileURLWithPath: f.path).lastPathComponent)  ·  \(f.rule.tech)",
                                 date: last, risk: risk, riskNote: note)
            projects[f.project, default: DevProject(path: f.project, name: URL(fileURLWithPath: f.project).lastPathComponent,
                                                     lastActivity: last, artifacts: [])].artifacts.append(item)
        }
        return projects.values.sorted { $0.total > $1.total }
    }

    /// Last time the project was touched: git activity or files near the top.
    static func lastActivity(_ project: String) -> Date? {
        var latest: Date? = nil
        func consider(_ d: Date?) { if let d, d > (latest ?? .distantPast) { latest = d } }
        // Not FETCH_HEAD or index: editors refresh them in the background.
        for g in [".git/HEAD", ".git/logs/HEAD"] {
            consider(FS.modDate(URL(fileURLWithPath: project + "/" + g)))
        }
        func scan(_ dir: URL, depth: Int, budget: inout Int) {
            guard budget > 0 else { return }
            let items = (try? FS.fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                                                        options: [.skipsHiddenFiles])) ?? []
            for u in items {
                budget -= 1
                if budget <= 0 { return }
                let n = u.lastPathComponent
                if artifactNames.contains(n) || n == "dist" { continue }
                let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
                consider(v?.contentModificationDate)
                if v?.isDirectory == true && depth < 2 { scan(u, depth: depth + 1, budget: &budget) }
            }
        }
        var budget = 1500
        scan(URL(fileURLWithPath: project), depth: 0, budget: &budget)
        return latest
    }
}

extension FastDir {
    /// Allocated size of a folder tree, using bulk directory reads.
    static func totalSize(_ path: String) -> Int64 {
        let size = 256 * 1024
        let buf = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { buf.deallocate() }
        var total: Int64 = 0
        var stack = [path]
        while let p = stack.popLast() {
            autoreleasepool {
                guard let entries = list(p, buffer: buf, size: size) else { return }
                for e in entries {
                    if e.type == 2 { stack.append(p + "/" + e.name) } else if e.type != 5 { total += e.size }
                }
            }
        }
        return total
    }
}

// MARK: - Docker

enum Docker {
    struct Usage: Identifiable {
        var id: String { type }
        let type: String
        let count: Int
        let active: Int
        let size: Int64
        let reclaimable: Int64
    }

    struct Image: Identifiable, Hashable {
        let id: String
        let repository: String
        let tag: String
        let size: Int64
        let containers: Int
        let created: String
        var name: String { repository == "<none>" ? "Image sans nom (\(id.prefix(12)))" : "\(repository):\(tag)" }
        var dangling: Bool { repository == "<none>" }
    }

    struct Container: Identifiable, Hashable {
        let id: String
        let name: String
        let image: String
        let state: String
        let status: String
        let size: Int64
        var running: Bool { state == "running" || state == "paused" || state == "restarting" }
    }

    struct Volume: Identifiable, Hashable {
        var id: String { name }
        let name: String
        let links: Int
        let size: Int64
        var anonymous: Bool { name.count == 64 && name.allSatisfy(\.isHexDigit) }
    }

    struct Report {
        var usage: [Usage] = []
        var images: [Image] = []
        var containers: [Container] = []
        var volumes: [Volume] = []
        var buildCache: Int64 = 0
        var buildCacheReclaimable: Int64 = 0
        var diskImage: Int64 = 0
    }

    enum State { case notInstalled, stopped, running }

    static var cli: String? {
        ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", "/Applications/Docker.app/Contents/Resources/bin/docker",
         FS.home.appendingPathComponent(".docker/bin/docker").path, FS.home.appendingPathComponent(".orbstack/bin/docker").path]
            .first { FS.fm.isExecutableFile(atPath: $0) }
    }

    static var appURL: URL? {
        ["/Applications/Docker.app", "/Applications/OrbStack.app"].map { URL(fileURLWithPath: $0) }.first { FS.exists($0) }
    }

    static func run(_ args: [String]) -> ShellResult {
        guard let cli else { return ShellResult(status: -1, out: "", err: "Docker n'est pas installé.") }
        return Shell.run(cli, args)
    }

    static var state: State {
        guard cli != nil else { return .notInstalled }
        return run(["info", "--format", "{{.ServerVersion}}"]).ok ? .running : .stopped
    }

    static func start() {
        if let app = appURL { NSWorkspace.shared.open(app) }
    }

    /// Docker prints sizes like "1.23GB" or "512kB" (decimal units).
    static func parseSize(_ s: String) -> Int64 {
        let t = s.split(separator: " ").first.map(String.init) ?? s
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("KB", 1e3), ("B", 1)]
        for (u, m) in units where t.hasSuffix(u) {
            return Int64((Double(t.dropLast(u.count)) ?? 0) * m)
        }
        return Int64(Double(t) ?? 0)
    }

    static func report() -> Report {
        var r = Report()
        let df = run(["system", "df", "--format", "{{json .}}"])
        for line in df.out.split(separator: "\n") {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            let type = o["Type"] as? String ?? ""
            let u = Usage(type: type, count: Int("\(o["TotalCount"] ?? "0")") ?? 0, active: Int("\(o["Active"] ?? "0")") ?? 0,
                          size: parseSize(o["Size"] as? String ?? "0B"), reclaimable: parseSize(o["Reclaimable"] as? String ?? "0B"))
            r.usage.append(u)
            if type == "Build Cache" { r.buildCache = u.size; r.buildCacheReclaimable = u.reclaimable }
        }
        let v = run(["system", "df", "-v", "--format", "{{json .}}"])
        if let o = try? JSONSerialization.jsonObject(with: Data(v.out.utf8)) as? [String: Any] {
            for i in o["Images"] as? [[String: Any]] ?? [] {
                r.images.append(Image(id: i["ID"] as? String ?? "", repository: i["Repository"] as? String ?? "<none>",
                                      tag: i["Tag"] as? String ?? "", size: parseSize(i["Size"] as? String ?? "0B"),
                                      containers: Int("\(i["Containers"] ?? "0")") ?? 0, created: i["CreatedSince"] as? String ?? ""))
            }
            for c in o["Containers"] as? [[String: Any]] ?? [] {
                r.containers.append(Container(id: c["ID"] as? String ?? "", name: c["Names"] as? String ?? "",
                                              image: c["Image"] as? String ?? "", state: c["State"] as? String ?? "",
                                              status: c["Status"] as? String ?? "", size: parseSize(c["Size"] as? String ?? "0B")))
            }
            for vol in o["Volumes"] as? [[String: Any]] ?? [] {
                r.volumes.append(Volume(name: vol["Name"] as? String ?? "", links: Int("\(vol["Links"] ?? "0")") ?? 0,
                                        size: parseSize(vol["Size"] as? String ?? "0B")))
            }
        }
        r.images.sort { $0.size > $1.size }
        r.volumes.sort { $0.size > $1.size }
        let raw = FS.home.appendingPathComponent("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw")
        if let v = try? raw.resourceValues(forKeys: [.totalFileAllocatedSizeKey]) { r.diskImage = Int64(v.totalFileAllocatedSize ?? 0) }
        return r
    }
}
