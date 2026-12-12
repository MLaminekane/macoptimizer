import Foundation
import CryptoKit
import ImageIO
import CoreGraphics

final class ScanProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    private var _path = ""
    private var _cancelled = false

    func tick(_ path: String, by n: Int = 1) {
        lock.lock(); _count += n; _path = path; lock.unlock()
    }
    var snapshot: (Int, String) { lock.lock(); defer { lock.unlock() }; return (_count, _path) }
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
}

struct FileGroup: Identifiable {
    let id = UUID()
    var items: [CleanItem]
    var size: Int64 { items.first?.size ?? 0 }
}

struct ClutterReport {
    var large: [CleanItem] = []
    var duplicates: [FileGroup] = []
    var similar: [FileGroup] = []
    var downloads: [CleanItem] = []
}

enum ClutterScanner {
    static let imageExts: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "webp", "gif", "bmp"]

    static func scan(root: URL, largeThreshold: Int64, progress: ScanProgress) -> ClutterReport {
        var report = ClutterReport()
        var files: [CleanItem] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey]
        let skip = Set([FS.library.path, FS.home.appendingPathComponent(".Trash").path])

        if let en = FS.fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                     errorHandler: { _, _ in true }) {
            let keySet = Set(keys)
            var done = false
            while !done && !progress.cancelled {
                autoreleasepool {
                    for _ in 0..<2000 {
                        guard let u = en.nextObject() as? URL else { done = true; return }
                        if skip.contains(u.path) { en.skipDescendants(); continue }
                        guard let rv = try? u.resourceValues(forKeys: keySet), rv.isRegularFile == true else { continue }
                        let size = Int64(rv.totalFileAllocatedSize ?? rv.fileSize ?? 0)
                        files.append(CleanItem(url: u, size: size, date: rv.contentModificationDate))
                        if files.count % 200 == 0 { progress.tick(u.path, by: 200) }
                    }
                }
            }
        }

        report.large = files.filter { $0.size >= largeThreshold }.sorted { $0.size > $1.size }

        // Duplicates: same size → same 16 KB head hash → same full hash.
        progress.tick("Recherche des doublons…", by: 0)
        let bySize = Dictionary(grouping: files.filter { $0.size >= 8192 }, by: \.size).filter { $0.value.count > 1 }
        for (_, group) in bySize {
            if progress.cancelled { break }
            let byHead = Dictionary(grouping: group) { hash($0.url, limit: 16384) ?? UUID().uuidString }
            for (_, g2) in byHead where g2.count > 1 {
                let byFull = Dictionary(grouping: g2) { hash($0.url, limit: nil) ?? UUID().uuidString }
                for (_, g3) in byFull where g3.count > 1 {
                    report.duplicates.append(FileGroup(items: g3.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }))
                }
            }
        }
        report.duplicates.sort { Int64($0.items.count - 1) * $0.size > Int64($1.items.count - 1) * $1.size }

        // Similar images via perceptual difference hash.
        progress.tick("Comparaison des images…", by: 0)
        let images = files.filter { imageExts.contains($0.url.pathExtension.lowercased()) && $0.size > 20_000 }
            .sorted { $0.size > $1.size }.prefix(4000)
        var hashes: [(CleanItem, UInt64)] = []
        for img in images {
            if progress.cancelled { break }
            if let h = dHash(img.url) { hashes.append((img, h)) }
        }
        var used = [Bool](repeating: false, count: hashes.count)
        for i in 0..<hashes.count where !used[i] {
            var group = [hashes[i].0]
            for j in (i + 1)..<max(i + 1, hashes.count) where !used[j] {
                if (hashes[i].1 ^ hashes[j].1).nonzeroBitCount <= 5 {
                    group.append(hashes[j].0)
                    used[j] = true
                }
            }
            if group.count > 1 {
                used[i] = true
                report.similar.append(FileGroup(items: group.sorted { $0.size > $1.size }))
            }
        }

        // Downloads (top level).
        let dl = FS.home.appendingPathComponent("Downloads")
        report.downloads = FS.children(dl).filter { !$0.lastPathComponent.hasPrefix(".") }.map { u in
            let added = (try? u.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
            return CleanItem(url: u, size: FS.size(u), date: added ?? FS.modDate(u))
        }.sorted { $0.size > $1.size }

        files = []
        Memory.relief()
        return report
    }

    static func hash(_ url: URL, limit: Int?) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        var read = 0
        while true {
            let chunk = h.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            if let limit {
                let take = min(chunk.count, limit - read)
                hasher.update(data: chunk.prefix(take))
                read += take
                if read >= limit { break }
            } else {
                hasher.update(data: chunk)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func dHash(_ url: URL) -> UInt64? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let w = 9, h = 8
        var pixels = [UInt8](repeating: 0, count: w * h)
        let ok = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(thumb, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var hash: UInt64 = 0
        for y in 0..<h {
            for x in 0..<8 where pixels[y * w + x] > pixels[y * w + x + 1] {
                hash |= 1 << UInt64(y * 8 + x)
            }
        }
        return hash
    }
}
