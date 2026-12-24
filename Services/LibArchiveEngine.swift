import CArchive
import Darwin
import Foundation

struct ArchiveEntryInfo: Equatable, Hashable {
    let path: String
    let isDirectory: Bool
    let size: Int64
    let modificationDate: Date?
    let isEncrypted: Bool
}

struct ArchiveInspection: Equatable {
    let formatName: String
    let entries: [ArchiveEntryInfo]
    let hasEncryptedEntries: Bool
    let matchedPassword: String?
    let totalUncompressedSize: Int64
}

struct LibArchiveExtractionResult: Equatable {
    let extractedCount: Int
    let matchedPassword: String?
}

/// Native macOS libarchive engine for archive inspection, safe extraction, partial extraction, and AES-256 ZIP encryption.
enum LibArchiveEngine {
    static let readableExtensions: Set<String> = [
        "zip", "7z", "rar", "tar", "tgz", "tbz", "tbz2", "txz",
        "gz", "gzip", "bz2", "bzip2", "xz", "lzma", "lz", "z"
    ]
    private static let rawExtensions: Set<String> = ["gz", "gzip", "bz2", "bzip2", "xz", "lzma", "lz", "z"]
    private static let errorDomain = "FinderX.LibArchive"
    static let passwordErrorCode = 401

    static func isSupportedArchiveExtension(for url: URL) -> Bool {
        guard !url.hasDirectoryPath else { return false }
        return readableExtensions.contains(url.pathExtension.lowercased())
    }

    static func canRead(_ url: URL) -> Bool {
        guard isSupportedArchiveExtension(for: url) else { return false }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.type] as? FileAttributeType) == .typeRegular
    }

    static func isPasswordError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
            return false
        }
        if nsError.domain == errorDomain && nsError.code == passwordErrorCode {
            return true
        }
        let msg = nsError.localizedDescription.lowercased()
        let markers = [
            "passphrase", "wrong password", "incorrect password", "invalid password",
            "bad password", "password required", "decryption failed", "encrypted",
            "密码错误", "密码不正确", "缺少密码", "需要密码", "解密失败"
        ]
        return markers.contains { msg.contains($0) }
    }

    private static func makeError(_ message: String, isPassword: Bool = false) -> Error {
        NSError(domain: errorDomain, code: isPassword ? passwordErrorCode : 1, userInfo: [
            NSLocalizedDescriptionKey: message
        ])
    }

    private static let archiveEOF: Int32 = 1
    private static let archiveWarn: Int32 = -20

    private static func check(_ code: Int32, _ archive: OpaquePointer, allowWarning: Bool = false) throws {
        if code >= 0 || (allowWarning && code == archiveWarn) {
            return
        }
        let detail = archive_error_string(archive).map { String(cString: $0) } ?? L("未知归档错误", "Unknown archive error")
        let isPw = isPasswordDetail(detail)
        let message = isPw
            ? L("密码不正确或需要解压密码：\(detail)", "Incorrect or missing archive password: \(detail)")
            : L("归档操作失败：\(detail)", "Archive operation failed: \(detail)")
        throw makeError(message, isPassword: isPw)
    }

    private static func isPasswordDetail(_ detail: String) -> Bool {
        let lower = detail.lowercased()
        let markers = [
            "passphrase", "wrong password", "incorrect password", "invalid password",
            "bad password", "password required", "decryption failed"
        ]
        return markers.contains { lower.contains($0) }
    }

    private static func configureReader(
        _ reader: OpaquePointer,
        archiveURL: URL,
        password: String?
    ) throws {
        try check(archive_read_support_filter_all(reader), reader)
        try check(archive_read_support_format_all(reader), reader)
        if rawExtensions.contains(archiveURL.pathExtension.lowercased()) {
            try check(archive_read_support_format_raw(reader), reader)
        }
        // Preserve raw legacy filename bytes (e.g. Windows GBK/GB18030 ZIPs without UTF-8 flag)
        // so libarchive does not fail locale conversion; we decode UTF-8 / legacy encodings explicitly.
        _ = archive_read_set_options(reader, "hdrcharset=BINARY")
        if let password, !password.isEmpty {
            try check(archive_read_add_passphrase(reader, password), reader)
        }
        try check(archive_read_open_filename(reader, archiveURL.path, 65_536), reader)
    }

    static func decodeArchivePathBytes(_ bytes: [UInt8]) -> String {
        guard !bytes.isEmpty else { return "" }
        // 1. Strict UTF-8 first (covers ASCII, macOS/Linux ZIPs, UTF-8 ZIPs missing bit 11, 7z, RAR, PAX)
        if let utf8 = String(bytes: bytes, encoding: .utf8) {
            return utf8
        }
        // 2. Prioritized fallback encodings for legacy non-UTF-8 archives (Windows Chinese/CJK/Western ZIPs)
        let cfFallbacks: [CFStringEncodings] = [
            .GB_18030_2000,   // Simplified Chinese (superset of GBK & GB2312)
            .big5,            // Traditional Chinese
            .dosJapanese,     // Shift-JIS / CP932
            .dosKorean        // EUC-KR / CP949
        ]
        var fallbackEncodings = cfFallbacks.map {
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding($0.rawValue)))
        }
        fallbackEncodings.append(.windowsCP1252)
        for encoding in fallbackEncodings {
            if let decoded = String(bytes: bytes, encoding: encoding) {
                return decoded
            }
        }
        // 3. Lossless fallback guaranteeing valid UTF-8 for APFS/HFS+
        return String(bytes: bytes, encoding: .isoLatin1) ?? String(decoding: bytes, as: UTF8.self)
    }

    private static func rawBytes(from cString: UnsafePointer<CChar>?) -> [UInt8]? {
        guard let cString else { return nil }
        let length = strlen(cString)
        guard length > 0 else { return [] }
        return Array(UnsafeBufferPointer(
            start: UnsafeRawPointer(cString).assumingMemoryBound(to: UInt8.self),
            count: length
        ))
    }

    private static func entryPathname(_ entry: OpaquePointer) -> String {
        if let utf8Bytes = rawBytes(from: archive_entry_pathname_utf8(entry)), !utf8Bytes.isEmpty,
           let validUTF8 = String(bytes: utf8Bytes, encoding: .utf8) {
            return validUTF8
        }
        guard let bytes = rawBytes(from: archive_entry_pathname(entry)) else { return "" }
        return decodeArchivePathBytes(bytes)
    }

    private static func entrySymlink(_ entry: OpaquePointer) -> String {
        if let utf8Bytes = rawBytes(from: archive_entry_symlink_utf8(entry)), !utf8Bytes.isEmpty,
           let validUTF8 = String(bytes: utf8Bytes, encoding: .utf8) {
            return validUTF8
        }
        guard let bytes = rawBytes(from: archive_entry_symlink(entry)) else { return "" }
        return decodeArchivePathBytes(bytes)
    }

    static func displayEntryPath(_ rawName: String) -> String {
        var path = rawName
        while path.hasPrefix("./") { path.removeFirst(2) }
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }

    // MARK: - Inspection (Preview without extracting)

    static func inspect(archiveURL: URL, candidatePasswords: [String] = [], progress: Progress = Progress()) throws -> ArchiveInspection {
        let attempts: [String?] = candidatePasswords.isEmpty ? [nil] : candidatePasswords.map { Optional($0) } + [nil]
        var seen = Set<String>()
        let uniqueAttempts = attempts.filter { seen.insert($0 ?? "\0").inserted }
        var lastPasswordError: Error?

        for candidate in uniqueAttempts {
            if progress.isCancelled { throw CocoaError(.userCancelled) }
            do {
                return try inspectOnce(archiveURL: archiveURL, password: candidate, progress: progress)
            } catch {
                if isPasswordError(error) {
                    lastPasswordError = error
                    continue
                }
                throw error
            }
        }
        throw lastPasswordError ?? makeError(L("需要密码才能查看此加密归档。", "A password is required to inspect this encrypted archive."), isPassword: true)
    }

    private static func inspectOnce(archiveURL: URL, password: String?, progress: Progress) throws -> ArchiveInspection {
        guard let reader = archive_read_new() else {
            throw makeError(L("无法初始化系统归档读取器。", "Could not initialize system archive reader."))
        }
        defer { _ = archive_read_free(reader) }
        try configureReader(reader, archiveURL: archiveURL, password: password)

        var entries: [ArchiveEntryInfo] = []
        var totalSize: Int64 = 0
        var hasEncrypted = false
        var verifiedEncryptedRead = false
        var formatName = archiveURL.pathExtension.uppercased()
        var entryPtr: OpaquePointer?

        while true {
            if progress.isCancelled { throw CocoaError(.userCancelled) }
            let status = archive_read_next_header(reader, &entryPtr)
            if status == archiveEOF { break }
            try check(status, reader, allowWarning: true)
            guard let entry = entryPtr else { continue }

            if let rawFmt = archive_format_name(reader) {
                formatName = String(cString: rawFmt)
            }

            let rawPath = entryPathname(entry)
            let isRawFormat = archive_format(reader) == ARCHIVE_FORMAT_RAW
            let cleanPath: String
            if isRawFormat && (rawPath.isEmpty || rawPath == "data") {
                cleanPath = archiveURL.deletingPathExtension().lastPathComponent
            } else {
                cleanPath = displayEntryPath(rawPath)
            }
            guard !cleanPath.isEmpty, cleanPath != "." else {
                _ = archive_read_data_skip(reader)
                continue
            }

            let fileType = archive_entry_filetype(entry)
            let isDirectory = (fileType == 0o040000) || rawPath.hasSuffix("/")
            let size = archive_entry_size_is_set(entry) != 0 ? max(0, archive_entry_size(entry)) : 0
            let mtime: Date? = archive_entry_mtime_is_set(entry) != 0
                ? Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(entry)))
                : nil
            let entryEncrypted = archive_entry_is_encrypted(entry) != 0 || archive_entry_is_metadata_encrypted(entry) != 0
            if entryEncrypted { hasEncrypted = true }
            if !isDirectory { totalSize += size }

            entries.append(ArchiveEntryInfo(
                path: cleanPath,
                isDirectory: isDirectory,
                size: size,
                modificationDate: mtime,
                isEncrypted: entryEncrypted
            ))

            // Verify decryption on the first non-empty encrypted regular file if a password was supplied.
            if entryEncrypted && !isDirectory && size > 0 && !verifiedEncryptedRead {
                if let password, !password.isEmpty {
                    var probe = [UInt8](repeating: 0, count: 64)
                    let readBytes = archive_read_data(reader, &probe, probe.count)
                    if readBytes < 0 {
                        try check(Int32(readBytes), reader)
                    }
                    verifiedEncryptedRead = true
                }
            }
            _ = archive_read_data_skip(reader)
        }

        if progress.isCancelled { throw CocoaError(.userCancelled) }
        if archive_read_has_encrypted_entries(reader) > 0 {
            hasEncrypted = true
        }

        let matched = (hasEncrypted && verifiedEncryptedRead) ? password : nil
        return ArchiveInspection(
            formatName: formatName,
            entries: entries,
            hasEncryptedEntries: hasEncrypted,
            matchedPassword: matched,
            totalUncompressedSize: totalSize
        )
    }

    // MARK: - AES-256 Encrypted ZIP Creation

    static func createEncryptedZip(
        sources: [URL],
        root: URL,
        explicitEntries: [URL]?,
        archiveURL: URL,
        level: ArchiveCompressionLevel,
        flags: ArchiveFlags,
        password: String,
        progress: Progress,
        onBytes: @escaping (Int64) -> Void
    ) throws {
        guard !password.isEmpty else {
            throw makeError(L("请输入加密密码。", "Enter an encryption password."))
        }
        guard let writer = archive_write_new() else {
            throw makeError(L("无法初始化系统归档写入器。", "Could not initialize system archive writer."))
        }
        defer { _ = archive_write_free(writer) }

        try check(archive_write_set_format_zip(writer), writer)
        try check(archive_write_set_options(writer, "zip:encryption=aes256,compression-level=\(level.rawValue)"), writer)
        try check(archive_write_set_passphrase(writer, password), writer)
        try check(archive_write_open_filename(writer, archiveURL.path), writer)

        let fm = FileManager.default
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
        var writtenBytes: Int64 = 0
        var lastReport = ProcessInfo.processInfo.systemUptime

        func reportProgress(_ force: Bool = false) {
            let now = ProcessInfo.processInfo.systemUptime
            guard force || now - lastReport >= 0.1 else { return }
            lastReport = now
            onBytes(writtenBytes)
        }

        func addEntry(url: URL, archiveName: String) throws {
            if progress.isCancelled { throw CocoaError(.userCancelled) }
            let attrs = try fm.attributesOfItem(atPath: url.path)
            guard let entry = archive_entry_new() else {
                throw makeError(L("无法创建归档条目。", "Could not create archive entry."))
            }
            defer { archive_entry_free(entry) }

            archive_entry_set_pathname(entry, archiveName)
            let perm = mode_t((attrs[.posixPermissions] as? NSNumber)?.uint16Value ?? 0o644)
            archive_entry_set_perm(entry, perm)
            if let mdate = attrs[.modificationDate] as? Date {
                let seconds = time_t(mdate.timeIntervalSince1970)
                archive_entry_set_mtime(entry, seconds, 0)
            }

            let fileType = attrs[.type] as? FileAttributeType
            switch fileType {
            case .typeDirectory:
                archive_entry_set_filetype(entry, 0o040000)
                archive_entry_set_size(entry, 0)
                try check(archive_write_header(writer, entry), writer)
            case .typeSymbolicLink:
                archive_entry_set_filetype(entry, 0o120000)
                archive_entry_set_symlink(entry, try fm.destinationOfSymbolicLink(atPath: url.path))
                archive_entry_set_size(entry, 0)
                try check(archive_write_header(writer, entry), writer)
            case .typeRegular:
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                archive_entry_set_filetype(entry, 0o100000)
                archive_entry_set_size(entry, size)
                try check(archive_write_header(writer, entry), writer)

                let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
                guard fd >= 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
                defer { close(fd) }
                var buffer = [UInt8](repeating: 0, count: 65_536)
                while true {
                    if progress.isCancelled { throw CocoaError(.userCancelled) }
                    let readCount = read(fd, &buffer, buffer.count)
                    if readCount == 0 { break }
                    if readCount < 0 {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                    let wrote = buffer.withUnsafeBytes { ptr in
                        archive_write_data(writer, ptr.baseAddress, readCount)
                    }
                    if wrote < 0 { try check(Int32(wrote), writer) }
                    writtenBytes += Int64(wrote)
                    reportProgress()
                }
            default:
                return
            }
            try check(archive_write_finish_entry(writer), writer)
        }

        if let explicitEntries {
            for itemURL in explicitEntries {
                let resolved = itemURL.resolvingSymlinksInPath().standardizedFileURL
                guard resolved.path.hasPrefix(rootPrefix) else { continue }
                let relative = String(resolved.path.dropFirst(rootPrefix.count))
                guard !relative.isEmpty, !shouldExclude(relativePath: relative, flags: flags) else { continue }
                try addEntry(url: resolved, archiveName: relative)
            }
        } else {
            let omitRoot = sources.count == 1 && flags.includes(.omitRootFolder)
            for source in sources {
                let resolvedSource = source.resolvingSymlinksInPath().standardizedFileURL
                let sourceValues = try resolvedSource.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                let isDir = sourceValues.isDirectory == true && sourceValues.isSymbolicLink != true
                let rootName = resolvedSource.lastPathComponent

                if !isDir {
                    if !shouldExclude(relativePath: rootName, flags: flags) {
                        try addEntry(url: resolvedSource, archiveName: rootName)
                    }
                    continue
                }

                if !omitRoot {
                    try addEntry(url: resolvedSource, archiveName: rootName)
                }

                let basePrefix = resolvedSource.path.hasSuffix("/") ? resolvedSource.path : resolvedSource.path + "/"
                guard let enumerator = fm.enumerator(
                    at: resolvedSource,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: []
                ) else { continue }

                for case let child as URL in enumerator {
                    if progress.isCancelled { throw CocoaError(.userCancelled) }
                    let resolvedChild = child.resolvingSymlinksInPath().standardizedFileURL
                    guard resolvedChild.path.hasPrefix(basePrefix) else { continue }
                    let relInside = String(resolvedChild.path.dropFirst(basePrefix.count))
                    let archiveName = omitRoot ? relInside : "\(rootName)/\(relInside)"
                    if shouldExclude(relativePath: archiveName, flags: flags) {
                        let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                        if vals?.isDirectory == true && vals?.isSymbolicLink != true {
                            enumerator.skipDescendants()
                        }
                        continue
                    }
                    try addEntry(url: child, archiveName: archiveName)
                }
            }
        }

        try check(archive_write_close(writer), writer)
        reportProgress(true)
    }

    // MARK: - Safe Extraction (Full or Selected Entries + Password Book Auto-Try)

    static func extract(
        archiveURL: URL,
        to destinationDirectory: URL,
        candidatePasswords: [String] = [],
        selectedEntryPaths: Set<String>? = nil,
        flags: ArchiveFlags = [],
        progress: Progress = Progress()
    ) throws -> LibArchiveExtractionResult {
        let attempts: [String?] = candidatePasswords.isEmpty ? [nil] : candidatePasswords.map { Optional($0) } + [nil]
        var seen = Set<String>()
        let uniqueAttempts = attempts.filter { seen.insert($0 ?? "\0").inserted }
        var lastPasswordError: Error?

        let fm = FileManager.default
        for candidate in uniqueAttempts {
            if progress.isCancelled { throw CocoaError(.userCancelled) }
            // Clean destination before retry
            if let existing = try? fm.contentsOfDirectory(at: destinationDirectory, includingPropertiesForKeys: nil) {
                for item in existing { try? fm.removeItem(at: item) }
            }
            do {
                let count = try extractOnce(
                    archiveURL: archiveURL,
                    to: destinationDirectory,
                    password: candidate,
                    selectedEntryPaths: selectedEntryPaths,
                    flags: flags,
                    progress: progress
                )
                return LibArchiveExtractionResult(extractedCount: count, matchedPassword: candidate)
            } catch {
                if isPasswordError(error) {
                    lastPasswordError = error
                    continue
                }
                throw error
            }
        }
        throw lastPasswordError ?? makeError(L("无法解压：密码错误或需要密码。", "Extraction failed: wrong or missing password."), isPassword: true)
    }

    private static func extractOnce(
        archiveURL: URL,
        to destinationDirectory: URL,
        password: String?,
        selectedEntryPaths: Set<String>?,
        flags: ArchiveFlags,
        progress: Progress
    ) throws -> Int {
        guard let reader = archive_read_new() else {
            throw makeError(L("无法初始化系统归档读取器。", "Could not initialize system archive reader."))
        }
        defer { _ = archive_read_free(reader) }

        try configureReader(reader, archiveURL: archiveURL, password: password)

        let fm = FileManager.default
        let resolvedDest = destinationDirectory.resolvingSymlinksInPath().standardizedFileURL
        let destPrefix = resolvedDest.path.hasSuffix("/") ? resolvedDest.path : resolvedDest.path + "/"
        var extractedCount = 0
        var directoryMetadata: [(URL, Date?, Int?)] = []
        var entryPtr: OpaquePointer?

        while true {
            if progress.isCancelled { throw CocoaError(.userCancelled) }
            let status = archive_read_next_header(reader, &entryPtr)
            if status == archiveEOF { break }
            try check(status, reader, allowWarning: true)
            guard let entry = entryPtr else { continue }

            // Reject hardlinks for security
            if archive_entry_hardlink(entry) != nil {
                throw makeError(L("出于安全考虑，已拒绝包含硬链接的归档。", "Refused archive containing hard links for security."))
            }

            let rawPath = entryPathname(entry)
            let isRawFormat = archive_format(reader) == ARCHIVE_FORMAT_RAW
            let cleanPath: String
            if isRawFormat && (rawPath.isEmpty || rawPath == "data") {
                cleanPath = archiveURL.deletingPathExtension().lastPathComponent
            } else {
                cleanPath = displayEntryPath(rawPath)
            }
            guard !cleanPath.isEmpty, cleanPath != "." else {
                _ = archive_read_data_skip(reader)
                continue
            }

            // Security: Reject absolute paths and path traversal
            try validateSafeRelativePath(cleanPath)

            // Filter by selected entries if partial extraction
            if let selectedEntryPaths, !matchesSelection(cleanPath, selected: selectedEntryPaths) {
                _ = archive_read_data_skip(reader)
                continue
            }

            // Filter by ArchiveFlags
            if shouldExclude(relativePath: cleanPath, flags: flags) {
                _ = archive_read_data_skip(reader)
                continue
            }

            let targetURL = resolvedDest.appendingPathComponent(cleanPath).standardizedFileURL
            guard targetURL.path.hasPrefix(destPrefix) else {
                throw makeError(L("出于安全考虑，已拒绝越界路径：\(cleanPath)", "Refused out-of-bounds archive path: \(cleanPath)"))
            }

            let fileType = archive_entry_filetype(entry)
            let isDirectory = (fileType == 0o040000) || rawPath.hasSuffix("/")
            let mtime: Date? = archive_entry_mtime_is_set(entry) != 0
                ? Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(entry)))
                : nil
            let perm = Int(archive_entry_perm(entry) & 0o777)

            if isDirectory {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
                directoryMetadata.append((targetURL, mtime, perm > 0 ? perm : nil))
                extractedCount += 1
                _ = archive_read_data_skip(reader)
                continue
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            if fileType == 0o120000 { // Symlink
                let linkTarget = entrySymlink(entry)
                try validateSafeSymlink(targetURL: targetURL, linkDestination: linkTarget, rootPrefix: destPrefix)
                try fm.createSymbolicLink(atPath: targetURL.path, withDestinationPath: linkTarget)
                extractedCount += 1
                _ = archive_read_data_skip(reader)
                continue
            }

            guard fileType == 0o100000 || fileType == 0 else {
                throw makeError(L("出于安全考虑，已拒绝包含设备或特殊文件的归档。", "Refused archive containing special or device files."))
            }

            // Regular file
            let fd = open(targetURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
            guard fd >= 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            defer { close(fd) }

            var buffer = [UInt8](repeating: 0, count: 65_536)
            while true {
                if progress.isCancelled { throw CocoaError(.userCancelled) }
                let readCount = archive_read_data(reader, &buffer, buffer.count)
                if readCount == 0 { break }
                if readCount < 0 {
                    try check(Int32(readCount), reader)
                }
                var offset = 0
                while offset < readCount {
                    let wrote = buffer.withUnsafeBytes { ptr in
                        write(fd, ptr.baseAddress!.advanced(by: offset), readCount - offset)
                    }
                    if wrote < 0 {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                    offset += wrote
                }
            }

            var attrs: [FileAttributeKey: Any] = [:]
            if let mtime { attrs[.modificationDate] = mtime }
            if perm > 0 { attrs[.posixPermissions] = perm }
            if !attrs.isEmpty { try? fm.setAttributes(attrs, ofItemAtPath: targetURL.path) }
            extractedCount += 1
        }

        // Apply directory metadata deepest-first so readonly directories don't block child creation
        for (dirURL, mtime, perm) in directoryMetadata.sorted(by: { $0.0.path.count > $1.0.path.count }) {
            var attrs: [FileAttributeKey: Any] = [:]
            if let mtime { attrs[.modificationDate] = mtime }
            if let perm { attrs[.posixPermissions] = perm | 0o200 }
            if !attrs.isEmpty { try? fm.setAttributes(attrs, ofItemAtPath: dirURL.path) }
        }

        return extractedCount
    }

    // MARK: - On-Demand Single Entry Extraction (Drag-Out / File Promise)

    /// Extracts a single file or subfolder from an archive directly to `destinationURL`,
    /// stripping any ancestor path components inside the archive.
    static func extractItem(
        archiveURL: URL,
        entryPath: String,
        isDirectory: Bool,
        to destinationURL: URL,
        candidatePasswords: [String] = [],
        progress: Progress = Progress()
    ) throws -> LibArchiveExtractionResult {
        let normalizedTarget = displayEntryPath(entryPath)
        try validateSafeRelativePath(normalizedTarget)

        let attempts: [String?] = candidatePasswords.isEmpty ? [nil] : candidatePasswords.map { Optional($0) } + [nil]
        var seen = Set<String>()
        let uniqueAttempts = attempts.filter { seen.insert($0 ?? "\0").inserted }
        var lastPasswordError: Error?

        let fm = FileManager.default
        for candidate in uniqueAttempts {
            if progress.isCancelled { throw CocoaError(.userCancelled) }
            if fm.fileExists(atPath: destinationURL.path) {
                try? fm.removeItem(at: destinationURL)
            }
            do {
                let count = try extractItemOnce(
                    archiveURL: archiveURL,
                    entryPath: normalizedTarget,
                    isDirectory: isDirectory,
                    to: destinationURL,
                    password: candidate,
                    progress: progress
                )
                return LibArchiveExtractionResult(extractedCount: count, matchedPassword: candidate)
            } catch {
                try? fm.removeItem(at: destinationURL)
                if isPasswordError(error) {
                    lastPasswordError = error
                    continue
                }
                throw error
            }
        }
        throw lastPasswordError ?? makeError(L("无法提取：密码错误或需要密码。", "Extraction failed: wrong or missing password."), isPassword: true)
    }

    private static func extractItemOnce(
        archiveURL: URL,
        entryPath: String,
        isDirectory targetIsDirectory: Bool,
        to destinationURL: URL,
        password: String?,
        progress: Progress
    ) throws -> Int {
        guard let reader = archive_read_new() else {
            throw makeError(L("无法初始化系统归档读取器。", "Could not initialize system archive reader."))
        }
        defer { _ = archive_read_free(reader) }

        try configureReader(reader, archiveURL: archiveURL, password: password)

        let fm = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let resolvedDest: URL
        if targetIsDirectory {
            try fm.createDirectory(at: destinationURL, withIntermediateDirectories: true)
            resolvedDest = destinationURL.resolvingSymlinksInPath().standardizedFileURL
        } else {
            resolvedDest = destinationURL.standardizedFileURL
        }
        let destPrefix = resolvedDest.path.hasSuffix("/") ? resolvedDest.path : resolvedDest.path + "/"
        let folderPrefix = entryPath + "/"

        var extractedCount = 0
        var directoryMetadata: [(URL, Date?, Int?)] = []
        var entryPtr: OpaquePointer?

        while true {
            if progress.isCancelled { throw CocoaError(.userCancelled) }
            let status = archive_read_next_header(reader, &entryPtr)
            if status == archiveEOF { break }
            try check(status, reader, allowWarning: true)
            guard let entry = entryPtr else { continue }

            let rawPath = entryPathname(entry)
            let isRawFormat = archive_format(reader) == ARCHIVE_FORMAT_RAW
            let cleanPath: String
            if isRawFormat && (rawPath.isEmpty || rawPath == "data") {
                cleanPath = archiveURL.deletingPathExtension().lastPathComponent
            } else {
                cleanPath = displayEntryPath(rawPath)
            }
            guard !cleanPath.isEmpty, cleanPath != "." else {
                _ = archive_read_data_skip(reader)
                continue
            }

            let targetURL: URL
            if !targetIsDirectory {
                guard cleanPath == entryPath else {
                    _ = archive_read_data_skip(reader)
                    continue
                }
                targetURL = resolvedDest
            } else {
                if cleanPath == entryPath {
                    let mtime: Date? = archive_entry_mtime_is_set(entry) != 0
                        ? Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(entry)))
                        : nil
                    let perm = Int(archive_entry_perm(entry) & 0o777)
                    directoryMetadata.append((resolvedDest, mtime, perm > 0 ? perm : nil))
                    extractedCount += 1
                    _ = archive_read_data_skip(reader)
                    continue
                }
                guard cleanPath.hasPrefix(folderPrefix) else {
                    _ = archive_read_data_skip(reader)
                    continue
                }
                let subRelative = String(cleanPath.dropFirst(folderPrefix.count))
                guard !subRelative.isEmpty else {
                    _ = archive_read_data_skip(reader)
                    continue
                }
                try validateSafeRelativePath(subRelative)
                let candidateURL = resolvedDest.appendingPathComponent(subRelative).standardizedFileURL
                guard candidateURL.path.hasPrefix(destPrefix) else {
                    throw makeError(L("出于安全考虑，已拒绝越界路径：\(cleanPath)", "Refused out-of-bounds archive path: \(cleanPath)"))
                }
                targetURL = candidateURL
            }

            if archive_entry_hardlink(entry) != nil {
                throw makeError(L("出于安全考虑，已拒绝包含硬链接的归档。", "Refused archive containing hard links for security."))
            }

            let fileType = archive_entry_filetype(entry)
            let isDirEntry = (fileType == 0o040000) || rawPath.hasSuffix("/")
            let mtime: Date? = archive_entry_mtime_is_set(entry) != 0
                ? Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(entry)))
                : nil
            let perm = Int(archive_entry_perm(entry) & 0o777)

            if isDirEntry {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
                directoryMetadata.append((targetURL, mtime, perm > 0 ? perm : nil))
                extractedCount += 1
                _ = archive_read_data_skip(reader)
                continue
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            if fileType == 0o120000 { // Symlink
                let linkTarget = entrySymlink(entry)
                if targetIsDirectory {
                    try validateSafeSymlink(targetURL: targetURL, linkDestination: linkTarget, rootPrefix: destPrefix)
                    try fm.createSymbolicLink(atPath: targetURL.path, withDestinationPath: linkTarget)
                    extractedCount += 1
                } else {
                    throw makeError(L("出于安全考虑，已拒绝单独提取符号链接。", "Refused to extract standalone symbolic link for security."))
                }
                _ = archive_read_data_skip(reader)
                continue
            }

            guard fileType == 0o100000 || fileType == 0 else {
                throw makeError(L("出于安全考虑，已拒绝包含设备或特殊文件的归档。", "Refused archive containing special or device files."))
            }

            let fd = open(targetURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
            guard fd >= 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            defer { close(fd) }

            var buffer = [UInt8](repeating: 0, count: 65_536)
            while true {
                if progress.isCancelled { throw CocoaError(.userCancelled) }
                let readCount = archive_read_data(reader, &buffer, buffer.count)
                if readCount == 0 { break }
                if readCount < 0 {
                    try check(Int32(readCount), reader)
                }
                var offset = 0
                while offset < readCount {
                    let wrote = buffer.withUnsafeBytes { ptr in
                        write(fd, ptr.baseAddress!.advanced(by: offset), readCount - offset)
                    }
                    if wrote < 0 {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                    offset += wrote
                }
            }

            var attrs: [FileAttributeKey: Any] = [:]
            if let mtime { attrs[.modificationDate] = mtime }
            if perm > 0 { attrs[.posixPermissions] = perm }
            if !attrs.isEmpty { try? fm.setAttributes(attrs, ofItemAtPath: targetURL.path) }
            extractedCount += 1

            if !targetIsDirectory { break }
        }

        for (dirURL, mtime, perm) in directoryMetadata.sorted(by: { $0.0.path.count > $1.0.path.count }) {
            var attrs: [FileAttributeKey: Any] = [:]
            if let mtime { attrs[.modificationDate] = mtime }
            if let perm { attrs[.posixPermissions] = perm | 0o200 }
            if !attrs.isEmpty { try? fm.setAttributes(attrs, ofItemAtPath: dirURL.path) }
        }

        guard extractedCount > 0 else {
            throw makeError(L("未在归档中找到目标项目：\(entryPath)", "Target entry not found in archive: \(entryPath)"))
        }

        return extractedCount
    }

    // MARK: - Path Validation & Filtering

    static func validateSafeRelativePath(_ path: String) throws {
        guard !path.hasPrefix("/"), !path.contains("\0") else {
            throw makeError(L("出于安全考虑，已拒绝非法归档路径：\(path)", "Refused unsafe archive path: \(path)"))
        }
        let components = path.split(separator: "/")
        guard !components.contains("..") else {
            throw makeError(L("出于安全考虑，已拒绝包含目录穿越 (..) 的归档路径：\(path)", "Refused archive path with directory traversal (..): \(path)"))
        }
    }

    private static func validateSafeSymlink(targetURL: URL, linkDestination: String, rootPrefix: String) throws {
        guard !linkDestination.isEmpty, !linkDestination.hasPrefix("/"), !linkDestination.contains("\0") else {
            throw makeError(L("出于安全考虑，已拒绝指向归档外部的符号链接。", "Refused symlink pointing outside the extraction folder."))
        }
        let resolved = targetURL.deletingLastPathComponent().appendingPathComponent(linkDestination).standardizedFileURL
        guard resolved.path.hasPrefix(rootPrefix) else {
            throw makeError(L("出于安全考虑，已拒绝越界符号链接。", "Refused symlink escaping the extraction folder."))
        }
    }

    private static func matchesSelection(_ path: String, selected: Set<String>) -> Bool {
        if selected.contains(path) { return true }
        for item in selected {
            if path.hasPrefix(item + "/") { return true }
        }
        return false
    }

    static func shouldExclude(relativePath: String, flags: ArchiveFlags) -> Bool {
        let components = relativePath.split(separator: "/").map(String.init)
        for comp in components {
            if flags.includes(.skipTemporary) {
                if comp == ".DS_Store" || comp == "__MACOSX" || comp == ".TemporaryItems" || comp.hasPrefix("._") {
                    return true
                }
            }
            if flags.includes(.skipRepositories) {
                if comp == ".git" || comp == ".svn" {
                    return true
                }
            }
            if flags.includes(.skipHidden) {
                if comp.hasPrefix(".") && comp != "." && comp != ".." {
                    return true
                }
            }
        }
        return false
    }
}
