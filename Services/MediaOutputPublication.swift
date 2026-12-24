import Darwin
import Foundation

/// Conservative limits for one logical media operation. These cap decoded/rasterized work
/// and the bytes we are willing to publish, not just the compressed input file size.
enum MediaResourceBudget {
    static let maxInputBytes: Int64 = 512 * 1024 * 1024
    static let maxOutputBytes: Int64 = 1024 * 1024 * 1024
    static let maxAVOutputBytes: Int64 = 4 * 1024 * 1024 * 1024
    static let maxDecodedImageBytes: Int64 = 256 * 1024 * 1024
    static let maxImagePixels: Int64 = 64_000_000
    static let maxThumbnailSourcePixels: Int64 = 128_000_000
    static let maxImageDimension = 32_768
    static let maxRasterPixels: Int64 = 32_000_000
    static let maxRasterDimension = 16_384
    static let maxPDFPages = 1_000
    static let maxRasterPDFPages = 500
    static let maxTotalRasterPixels: Int64 = 160_000_000
    static let maxRetainedRasterPixels: Int64 = 96_000_000

    struct RasterSize {
        let width: Int
        let height: Int
        let pixels: Int64
    }

    /// Guard floating dimensions and conversion to Int BEFORE allocating a bitmap context.
    static func rasterSize(width: CGFloat, height: CGFloat, scale: CGFloat) -> RasterSize? {
        guard width.isFinite, height.isFinite, scale.isFinite, width > 0, height > 0, scale > 0 else { return nil }
        let w = ceil(width * scale), h = ceil(height * scale)
        guard w.isFinite, h.isFinite, w > 0, h > 0,
              w <= CGFloat(maxRasterDimension), h <= CGFloat(maxRasterDimension) else { return nil }
        let wi = Int(w), hi = Int(h)
        let count = Int64(wi) * Int64(hi)
        guard count <= maxRasterPixels else { return nil }
        return RasterSize(width: wi, height: hi, pixels: count)
    }

    static func accumulating(_ value: Int64, into total: inout Int64, limit: Int64) -> Bool {
        guard value >= 0, total >= 0, total <= limit, value <= limit - total else { return false }
        total += value
        return true
    }
}

/// Same-volume private staging + exclusive publication, analogous to FileTransfer and archive
/// publication. Encoders never receive the final user-visible path. Only a complete, validated
/// owned payload is renamed into place; an existing file, directory or dangling symlink wins.
struct MediaOutputPublication {
    let directory: URL
    let staging: URL
    private let directoryIdentity: FileIdentity
    private let stagingIdentity: FileIdentity

    init(directory originalDirectory: URL) throws {
        let directory = originalDirectory.resolvingSymlinksInPath().standardizedFileURL
        let parentStatus = try fileStatus(at: directory)
        guard parentStatus.st_mode & S_IFMT == S_IFDIR else { throw fileSystemError(ENOTDIR, at: directory) }
        let identity = FileIdentity(parentStatus)
        let staging = try makeFileStagingDirectory(in: directory)
        let stageStatus = try fileStatus(at: staging)
        guard stageStatus.st_mode & S_IFMT == S_IFDIR else { throw fileSystemError(ENOTDIR, at: staging) }
        self.directory = directory
        self.staging = staging
        directoryIdentity = identity
        stagingIdentity = FileIdentity(stageStatus)
    }

    func payload(ext: String?) -> URL {
        staging.appendingPathComponent("payload" + (ext.map { "." + $0 } ?? ""), isDirectory: ext == nil)
    }

    func cleanup() {
        // Never remove another directory that happens to occupy our old path after a race.
        guard (try? FileIdentity(staging)) == stagingIdentity else { return }
        try? FileManager.default.removeItem(at: staging)
    }

    static func file(in directory: URL, baseName: String, ext: String,
                     maximumBytes: Int64 = MediaResourceBudget.maxOutputBytes,
                     writer: (URL) -> Bool) -> URL? {
        guard let stage = try? Self(directory: directory) else { return nil }
        defer { stage.cleanup() }
        let temporary = stage.payload(ext: ext)
        guard writer(temporary), !Task<Never, Never>.isCancelled else { return nil }
        return try? stage.publishFile(temporary, baseName: baseName, ext: ext, maximumBytes: maximumBytes)
    }

    func publishFile(_ temporary: URL, baseName: String, ext: String,
                     maximumBytes: Int64 = MediaResourceBudget.maxOutputBytes) throws -> URL {
        guard ownsPayload(temporary) else { throw fileSystemError(EINVAL, at: temporary) }
        let status = try fileStatus(at: temporary)
        guard status.st_mode & S_IFMT == S_IFREG, status.st_size > 0,
              status.st_size <= maximumBytes else { throw fileSystemError(EFBIG, at: temporary) }
        return try publish(temporary, baseName: baseName, ext: ext, identity: FileIdentity(status))
    }

    func publishDirectory(_ temporary: URL, baseName: String, expectedFiles: Int,
                          maximumBytes: Int64 = MediaResourceBudget.maxOutputBytes) throws -> URL {
        guard ownsPayload(temporary), expectedFiles > 0 else { throw fileSystemError(EINVAL, at: temporary) }
        let status = try fileStatus(at: temporary)
        guard status.st_mode & S_IFMT == S_IFDIR else { throw fileSystemError(ENOTDIR, at: temporary) }
        let contents = try FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil, options: [])
        guard contents.count == expectedFiles else { throw fileSystemError(EIO, at: temporary) }
        var total: Int64 = 0
        for file in contents {
            let child = try fileStatus(at: file)
            guard child.st_mode & S_IFMT == S_IFREG, child.st_size > 0,
                  MediaResourceBudget.accumulating(Int64(child.st_size), into: &total, limit: maximumBytes) else {
                throw fileSystemError(EFBIG, at: file)
            }
        }
        return try publish(temporary, baseName: baseName, ext: nil, identity: FileIdentity(status))
    }

    private func ownsPayload(_ url: URL) -> Bool {
        url.deletingLastPathComponent().standardizedFileURL.path == staging.standardizedFileURL.path
    }

    private func publish(_ temporary: URL, baseName: String, ext: String?, identity: FileIdentity) throws -> URL {
        guard !baseName.isEmpty, baseName != ".", baseName != "..", !baseName.contains("/"), !baseName.contains("\0"),
              ext.map({ !$0.isEmpty && !$0.contains("/") && !$0.contains("\0") }) ?? true else {
            throw fileSystemError(EINVAL, at: directory)
        }
        // Preserve the existing media name convention ("file 2.ext", "folder 2"). No
        // existence check before writing; exclusive rename is the collision arbiter.
        for index in 1...10_000 {
            guard !Task<Never, Never>.isCancelled,
                  try FileIdentity(directory) == directoryIdentity,
                  try FileIdentity(staging) == stagingIdentity,
                  try FileIdentity(temporary) == identity else {
                throw fileSystemError(ESTALE, at: temporary)
            }
            let name = baseName + (index == 1 ? "" : " \(index)") + (ext.map { "." + $0 } ?? "")
            let destination = directory.appendingPathComponent(name, isDirectory: ext == nil)
            do {
                try renameExclusive(temporary, to: destination)
                return destination
            } catch {
                let err = error as NSError
                guard err.domain == NSPOSIXErrorDomain, err.code == Int(EEXIST) || err.code == Int(ENOTEMPTY) else { throw error }
            }
        }
        throw fileSystemError(EEXIST, at: directory)
    }
}

/// Detect source replacement/mutation during a long encoder. Symlink inputs are allowed,
/// but their resolved target must remain the same regular file until publication.
struct MediaInputVersion: Equatable {
    let url: URL
    private let resolved: URL
    private let identity: FileIdentity
    let size: Int64
    private let modifiedSeconds: Int
    private let modifiedNanoseconds: Int
    private let changedSeconds: Int
    private let changedNanoseconds: Int

    init?(_ url: URL) {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard let status = try? fileStatus(at: resolved), status.st_mode & S_IFMT == S_IFREG,
              status.st_size > 0 else { return nil }
        self.url = url
        self.resolved = resolved
        self.identity = FileIdentity(status)
        size = Int64(status.st_size)
        modifiedSeconds = status.st_mtimespec.tv_sec
        modifiedNanoseconds = status.st_mtimespec.tv_nsec
        changedSeconds = status.st_ctimespec.tv_sec
        changedNanoseconds = status.st_ctimespec.tv_nsec
    }

    var isCurrent: Bool { Self(url) == self }
}
