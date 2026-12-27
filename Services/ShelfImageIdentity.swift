import AppKit
import CryptoKit
import ImageIO
import Darwin

/// Exact encoded identity plus an optional, full-sized raster identity. Never
/// use a downsampled/perceptual hash to discard another image.
struct ShelfImageIdentity: Equatable, Sendable {
    let encoded: SHA256.Digest
    let raster: SHA256.Digest?

    func matches(_ other: Self) -> Bool {
        encoded == other.encoded || (raster != nil && raster == other.raster)
    }

    static func make(_ data: Data) -> Self {
        Self(encoded: SHA256.hash(data: data), raster: rasterDigest(data))
    }

    private static func rasterDigest(_ data: Data) -> SHA256.Digest? {
        // Bound decoded work: huge/animated/high precision images still have
        // exact byte deduplication, but may not be merged on pixel similarity.
        guard data.count <= 32 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, height <= 10_485_760,
              width <= 10_485_760 / height,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.bitsPerComponent == 8,
              let space = image.colorSpace,
              space.model == .rgb,
              let name = space.name,
              name == CGColorSpace.sRGB || name == CGColorSpace.displayP3,
              let profile = space.copyICCData() else { return nil }
        // Keep RGB samples in their own standard source profile; projecting
        // Display P3 into sRGB could merge visibly distinct wide-gamut pixels.
        // Unsupported/unknown color profiles fall back to raw byte identity.
        // Do not collapse different EXIF orientations. Most clipboard PNGs
        // are already upright. Rotated images retain exact byte identity.
        guard (properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1 else { return nil }

        // 16-bit premultiplication has room for the full product of two
        // 8-bit alpha/color samples instead of rounding partially transparent
        // pixels down to the same 8-bit component.
        let row = width * 8
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 16, bytesPerRow: row, space: space,
                                      bitmapInfo: CGBitmapInfo.byteOrder16Big.rawValue |
                                          CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data else { return nil }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var digest = SHA256()
        digest.update(data: Data((name as String).utf8))
        digest.update(data: Data(profile as Data))
        let dimensions = [UInt64(width).littleEndian, UInt64(height).littleEndian]
        dimensions.withUnsafeBytes { digest.update(bufferPointer: $0) }
        digest.update(bufferPointer: UnsafeRawBufferPointer(start: pixels, count: row * height))
        return digest.finalize()
    }
}

/// Cache only active managed image identities, on the capture worker. Validate
/// identity before and after the read; never follow symbolic links or trust a
/// stale file in a newly occupied path.
final class ShelfActiveImageIdentityCache: @unchecked Sendable {
    private var values: [URL: (FileIdentity, ShelfPreviewIdentity, ShelfImageIdentity)] = [:]

    struct Match {
        let inode: FileIdentity
        let preview: ShelfPreviewIdentity
        func isCurrent(path: String) -> Bool {
            (try? FileIdentity(URL(fileURLWithPath: path))) == inode &&
                ShelfPreviewIdentity.read(path) == preview
        }
    }

    func matches(_ identity: ShelfImageIdentity, encodedSize: Int, activeURLs: [URL]) -> [String: Match] {
        let active = Set(activeURLs)
        values = values.filter { active.contains($0.key) }
        return Dictionary(uniqueKeysWithValues: active.compactMap { url -> (String, Match)? in
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, size > 0,
                  let inode = try? FileIdentity(url),
                  let preview = ShelfPreviewIdentity.read(url.path) else { return nil }
            let current: ShelfImageIdentity
            if let cached = values[url], cached.0 == inode, cached.1 == preview {
                current = cached.2
            } else {
                // A raw-only candidate can only match a file of equal size.
                // Large files cannot produce a canonical raster on either side.
                guard size == encodedSize || (size <= 32 * 1024 * 1024 && identity.raster != nil),
                      let read = Self.readIdentity(url: url, size: size, inode: inode) else { return nil }
                current = read
                guard (try? FileIdentity(url)) == inode, ShelfPreviewIdentity.read(url.path) == preview else { return nil }
                values[url] = (inode, preview, current)
            }
            return identity.matches(current) ? (url.path, Match(inode: inode, preview: preview)) : nil
        })
    }

    private static func readIdentity(url: URL, size: Int, inode: FileIdentity) -> ShelfImageIdentity? {
        // lstat alone leaves a check/read race. Open with NOFOLLOW and verify
        // the descriptor is the very same regular file we inspected.
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
              FileIdentity(before) == inode, before.st_size == size else { return nil }
        var data = Data()
        var hash = SHA256()
        let canRasterize = size <= 32 * 1024 * 1024
        if canRasterize { data.reserveCapacity(size) }
        var remaining = size
        do {
            while remaining > 0 {
                guard let chunk = try handle.read(upToCount: min(remaining, 1024 * 1024)),
                      !chunk.isEmpty else { return nil }
                remaining -= chunk.count
                if canRasterize { data.append(chunk) }
                else { hash.update(data: chunk) }
            }
        } catch { return nil }
        var after = stat()
        guard fstat(fd, &after) == 0, FileIdentity(after) == inode,
              before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { return nil }
        return canRasterize ? autoreleasepool { ShelfImageIdentity.make(data) } :
            ShelfImageIdentity(encoded: hash.finalize(), raster: nil)
    }

}
