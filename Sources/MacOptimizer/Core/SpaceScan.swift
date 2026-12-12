import Foundation
import Darwin

// MARK: - Tree

final class SpaceNode: Identifiable {
    let id = UUID()
    let path: String
    let name: String
    let isDir: Bool
    let isAggregate: Bool
    var size: Int64
    var itemCount = 0
    var children: [SpaceNode] = []
    weak var parent: SpaceNode?

    // Filled while scanning, before aggregation.
    fileprivate var smallBytes: Int64 = 0
    fileprivate var smallCount = 0

    init(path: String, name: String, isDir: Bool, isAggregate: Bool = false, size: Int64 = 0) {
        self.path = path
        self.name = name
        self.isDir = isDir
        self.isAggregate = isAggregate
        self.size = size
    }

    var url: URL { URL(fileURLWithPath: path) }

    var trail: [SpaceNode] {
        var out: [SpaceNode] = [self]
        var p = parent
        while let n = p { out.insert(n, at: 0); p = n.parent }
        return out
    }

    func removeChild(_ child: SpaceNode) {
        children.removeAll { $0 === child }
        var n: SpaceNode? = self
        while let cur = n { cur.size -= child.size; n = cur.parent }
    }
}

// MARK: - Fast directory listing (getattrlistbulk)

/// Reads a whole directory in a few syscalls, with names, types and allocated sizes,
/// instead of one stat per file.
enum FastDir {
    struct Entry {
        let name: String
        let type: UInt32 // 1 = file, 2 = directory, 5 = symlink
        let size: Int64
    }

    private static let ATTR_CMN_NAME: UInt32 = 0x0000_0001
    private static let ATTR_CMN_OBJTYPE: UInt32 = 0x0000_0008
    private static let ATTR_CMN_ERROR: UInt32 = 0x2000_0000
    private static let ATTR_CMN_RETURNED_ATTRS: UInt32 = 0x8000_0000
    private static let ATTR_FILE_ALLOCSIZE: UInt32 = 0x0000_0004

    static func list(_ path: String, buffer: UnsafeMutableRawPointer, size bufSize: Int) -> [Entry]? {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var al = attrlist()
        al.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        al.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_ERROR | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE
        al.fileattr = ATTR_FILE_ALLOCSIZE

        var out: [Entry] = []
        while true {
            let count = withUnsafeMutablePointer(to: &al) { getattrlistbulk(fd, $0, buffer, bufSize, 0) }
            if count <= 0 { break }
            var entry = buffer
            for _ in 0..<count {
                let length = Int(entry.loadUnaligned(as: UInt32.self))
                var f = entry + 4
                // attribute_set_t: common, vol, dir, file, fork
                let common = f.loadUnaligned(as: UInt32.self)
                let file = (f + 12).loadUnaligned(as: UInt32.self)
                f += 20
                if common & ATTR_CMN_ERROR != 0 { f += 4 }
                var name = ""
                if common & ATTR_CMN_NAME != 0 {
                    let offset = Int(f.loadUnaligned(as: Int32.self))
                    name = String(cString: (f + offset).assumingMemoryBound(to: CChar.self))
                    f += 8
                }
                var type: UInt32 = 0
                if common & ATTR_CMN_OBJTYPE != 0 {
                    type = f.loadUnaligned(as: UInt32.self)
                    f += 4
                }
                var size: Int64 = 0
                if file & ATTR_FILE_ALLOCSIZE != 0 {
                    size = f.loadUnaligned(as: Int64.self)
                }
                out.append(Entry(name: name, type: type, size: size))
                entry += length
            }
        }
        return out
    }
}

// MARK: - Parallel scanner

enum SpaceScanner {
    /// Never descended into: other volumes, virtual mirrors of the whole disk
    /// (/.nofollow and /.resolve would count everything twice), devices.
    static let skip: Set<String> = [
        "/System/Volumes", "/Volumes", "/dev", "/net", "/home", "/.nofollow", "/.resolve", "/.vol",
    ]
    static let keepThreshold: Int64 = 1_000_000

    static func scan(_ url: URL, progress: ScanProgress) -> SpaceNode {
        let rootPath = url.path
        let root = SpaceNode(path: rootPath, name: rootPath == "/" ? "Macintosh HD" : url.lastPathComponent, isDir: true)
        let walker = Walker(progress: progress)
        walker.run(root: root, threads: max(8, ProcessInfo.processInfo.activeProcessorCount * 2))
        root.itemCount = progress.snapshot.0
        finalize(root)
        // Pruning freed hundreds of thousands of nodes: hand the pages back.
        Memory.relief()
        return root
    }

    /// Computes sizes bottom-up and folds tiny entries into one aggregate per folder.
    @discardableResult
    private static func finalize(_ n: SpaceNode) -> Int64 {
        var total = n.smallBytes
        var small = n.smallBytes
        var smallCount = n.smallCount
        var kept: [SpaceNode] = []
        kept.reserveCapacity(n.children.count)
        for c in n.children {
            if c.isDir {
                let s = finalize(c)
                total += s
                if s >= keepThreshold { kept.append(c) } else { small += s; smallCount += 1 }
            } else {
                total += c.size
                kept.append(c)
            }
        }
        if small > 0 && smallCount > 0 {
            let agg = SpaceNode(path: n.path, name: "\(smallCount) petits éléments", isDir: false, isAggregate: true, size: small)
            agg.parent = n
            kept.append(agg)
        }
        kept.sort { $0.size > $1.size }
        n.children = kept
        n.size = total
        return total
    }

    private final class Walker: @unchecked Sendable {
        private let cond = NSCondition()
        private var stack: [SpaceNode] = []
        private var active = 0
        private let progress: ScanProgress

        init(progress: ScanProgress) { self.progress = progress }

        func run(root: SpaceNode, threads: Int) {
            stack = [root]
            let group = DispatchGroup()
            for _ in 0..<threads {
                group.enter()
                let t = Thread { [self] in work(); group.leave() }
                t.stackSize = 1 << 20
                t.qualityOfService = .userInitiated
                t.start()
            }
            group.wait()
        }

        private func work() {
            let bufSize = 512 * 1024
            let buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 16)
            defer { buf.deallocate() }
            var ticks = 0
            while true {
                cond.lock()
                while stack.isEmpty && active > 0 { cond.wait() }
                if stack.isEmpty {
                    cond.broadcast()
                    cond.unlock()
                    return
                }
                let node = stack.removeLast()
                active += 1
                cond.unlock()

                var newDirs: [SpaceNode] = []
                autoreleasepool {
                if !progress.cancelled, let entries = FastDir.list(node.path, buffer: buf, size: bufSize) {
                    let prefix = node.path == "/" ? "/" : node.path + "/"
                    for e in entries {
                        switch e.type {
                        case 2:
                            let p = prefix + e.name
                            if SpaceScanner.skip.contains(p) { continue }
                            let d = SpaceNode(path: p, name: e.name, isDir: true)
                            d.parent = node
                            node.children.append(d)
                            newDirs.append(d)
                        case 5:
                            continue
                        default:
                            if e.size >= SpaceScanner.keepThreshold {
                                let f = SpaceNode(path: prefix + e.name, name: e.name, isDir: false, size: e.size)
                                f.parent = node
                                node.children.append(f)
                            } else {
                                node.smallBytes += e.size
                                node.smallCount += 1
                            }
                        }
                    }
                    ticks += entries.count
                    if ticks > 2000 { progress.tick(node.path, by: ticks); ticks = 0 }
                }
                }

                cond.lock()
                stack.append(contentsOf: newDirs)
                active -= 1
                cond.broadcast()
                cond.unlock()
            }
        }
    }
}

// MARK: - Bubble layout

enum BubbleLayout {
    struct Bubble { var center: CGPoint; var radius: CGFloat }

    /// Greedy circle packing: largest in the middle, each next circle placed
    /// against an existing one, as close to the center as possible.
    static func layout(_ sizes: [Double], in rect: CGRect, gap: CGFloat = 10) -> [Bubble] {
        guard !sizes.isEmpty, rect.width > 10, rect.height > 10 else { return [] }
        let maxSize = sizes.max() ?? 1
        let radii = sizes.map { CGFloat(max(0.012, sqrt($0 / maxSize))) * 100 }
        var placed: [Bubble] = []
        let g: CGFloat = 4

        for r in radii {
            if placed.isEmpty { placed.append(Bubble(center: .zero, radius: r)); continue }
            var best: CGPoint?
            var bestScore = CGFloat.infinity
            for p in placed {
                for step in 0..<48 {
                    let a = CGFloat(step) / 48 * 2 * .pi
                    let d = p.radius + r + g
                    let c = CGPoint(x: p.center.x + cos(a) * d, y: p.center.y + sin(a) * d)
                    let fits = placed.allSatisfy { q in
                        hypot(q.center.x - c.x, q.center.y - c.y) >= q.radius + r + g - 0.01
                    }
                    guard fits else { continue }
                    // Prefer compact, slightly wide arrangements.
                    let score = hypot(c.x * 0.8, c.y * 1.15)
                    if score < bestScore { bestScore = score; best = c }
                }
            }
            placed.append(Bubble(center: best ?? CGPoint(x: CGFloat(placed.count) * 10, y: 0), radius: r))
        }

        // Fit into rect.
        let minX = placed.map { $0.center.x - $0.radius }.min()!, maxX = placed.map { $0.center.x + $0.radius }.max()!
        let minY = placed.map { $0.center.y - $0.radius }.min()!, maxY = placed.map { $0.center.y + $0.radius }.max()!
        let scale = min(rect.width / (maxX - minX), rect.height / (maxY - minY))
        let midX = (minX + maxX) / 2, midY = (minY + maxY) / 2
        return placed.map { b in
            Bubble(center: CGPoint(x: rect.midX + (b.center.x - midX) * scale, y: rect.midY + (b.center.y - midY) * scale),
                   radius: max(0, b.radius * scale - gap / 2))
        }
    }
}
