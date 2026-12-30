import AppKit
import CommonCrypto
import CryptoKit
import Foundation
import zlib

// MARK: - Errors

enum RaycastImportError: Error, LocalizedError, Equatable {
    case notFound
    case inaccessible
    case notRaycastExport
    case unsupportedSchemaVersion(Int)
    case corruptContainer(String)
    case wrongPassphrase
    case payloadTooLarge
    case invalidPayload
    case destination(String)

    var errorDescription: String? {
        switch self {
        case .notFound:
            return L("没有找到所选的 .rayconfig 文件。", "The selected .rayconfig file was not found.")
        case .inaccessible:
            return L("无法读取所选的 .rayconfig 文件。", "Cannot read the selected .rayconfig file.")
        case .notRaycastExport:
            return L("所选文件不是 Raycast v2.x 导出文件（缺少 RAYCFG3 文件头）。", "The selected file is not a Raycast v2.x export (missing RAYCFG3 header).")
        case .unsupportedSchemaVersion(let version):
            return L("不支持的 Raycast 导出格式版本（schemaVersion = \(version)），当前仅支持 Raycast v2.x（版本 3）。",
                     "Unsupported Raycast export schemaVersion (\(version)). Only Raycast v2.x (version 3) is supported.")
        case .corruptContainer(let detail):
            return L("Raycast 导出文件已损坏或格式异常：\(detail)", "Corrupt or malformed Raycast export: \(detail)")
        case .wrongPassphrase:
            return L("导出密码不正确，无法解密 .rayconfig 文件。请检查 Raycast → Settings → Advanced → Export 中的密码。",
                     "Incorrect export passphrase. Check your password in Raycast → Settings → Advanced → Export.")
        case .payloadTooLarge:
            return L("Raycast 导出文件解压后超出安全大小限制。", "Decompressed Raycast export exceeds the safety size limit.")
        case .invalidPayload:
            return L("无法解析 Raycast 导出内容中的 JSON 数据。", "Could not parse the decrypted Raycast JSON payload.")
        case .destination(let detail):
            return L("无法写入 Finder X 剪贴板历史：\(detail)", "Could not write Finder X clipboard history: \(detail)")
        }
    }
}

// MARK: - Pure-Swift RFC 7914 scrypt (CommonCrypto PBKDF2-HMAC-SHA256 + Salsa20/8)

enum RaycastScrypt {
    static func deriveKey(
        passphrase: Data,
        salt: Data,
        n: Int = 16_384,
        r: Int = 8,
        p: Int = 1,
        dkLen: Int = 32
    ) throws -> Data {
        guard n >= 2, (n & (n - 1)) == 0, r >= 1, p >= 1, dkLen >= 1 else {
            throw RaycastImportError.corruptContainer("invalid scrypt parameters")
        }
        let blockBytes = 128 * r
        var b = try pbkdf2HMACSHA256(password: passphrase, salt: salt, keyLength: p * blockBytes)
        defer { b.resetBytes(in: 0..<b.count) }

        for i in 0..<p {
            let offset = i * blockBytes
            var slice = Data(b[offset..<(offset + blockBytes)])
            roMix(&slice, r: r, n: n)
            b.replaceSubrange(offset..<(offset + blockBytes), with: slice)
            slice.resetBytes(in: 0..<slice.count)
        }

        return try pbkdf2HMACSHA256(password: passphrase, salt: b, keyLength: dkLen)
    }

    private static func pbkdf2HMACSHA256(password: Data, salt: Data, keyLength: Int) throws -> Data {
        var derived = Data(count: keyLength)
        let status: Int32 = derived.withUnsafeMutableBytes { derivedBuf in
            password.withUnsafeBytes { passBuf in
                salt.withUnsafeBytes { saltBuf in
                    let passPtr = passBuf.bindMemory(to: Int8.self).baseAddress
                    let saltPtr = saltBuf.bindMemory(to: UInt8.self).baseAddress
                    let outPtr = derivedBuf.bindMemory(to: UInt8.self).baseAddress
                    return CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr, password.count,
                        saltPtr, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        1,
                        outPtr, keyLength
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw RaycastImportError.corruptContainer("PBKDF2 derivation failed (\(status))")
        }
        return derived
    }

    private static func roMix(_ block: inout Data, r: Int, n: Int) {
        let wordsPerBlock = 32 * r
        var x = ContiguousArray<UInt32>(repeating: 0, count: wordsPerBlock)
        block.withUnsafeBytes { raw in
            for i in 0..<wordsPerBlock {
                let b0 = UInt32(raw[i * 4])
                let b1 = UInt32(raw[i * 4 + 1]) << 8
                let b2 = UInt32(raw[i * 4 + 2]) << 16
                let b3 = UInt32(raw[i * 4 + 3]) << 24
                x[i] = b0 | b1 | b2 | b3
            }
        }

        var v = ContiguousArray<UInt32>(repeating: 0, count: n * wordsPerBlock)
        var y = ContiguousArray<UInt32>(repeating: 0, count: wordsPerBlock)
        var t = ContiguousArray<UInt32>(repeating: 0, count: 16)

        v.withUnsafeMutableBufferPointer { vBuf in
            x.withUnsafeMutableBufferPointer { xBuf in
                y.withUnsafeMutableBufferPointer { yBuf in
                    t.withUnsafeMutableBufferPointer { tBuf in
                        let vPtr = vBuf.baseAddress!
                        let xPtr = xBuf.baseAddress!
                        let yPtr = yBuf.baseAddress!
                        let tPtr = tBuf.baseAddress!

                        for i in 0..<n {
                            (vPtr + i * wordsPerBlock).update(from: xPtr, count: wordsPerBlock)
                            blockMix(xPtr, yPtr, tPtr, r: r)
                            xPtr.update(from: yPtr, count: wordsPerBlock)
                        }

                        let mask = UInt32(n - 1)
                        let jWordOffset = (2 * r - 1) * 16
                        for _ in 0..<n {
                            let j = Int(xPtr[jWordOffset] & mask)
                            let vj = vPtr + j * wordsPerBlock
                            for k in 0..<wordsPerBlock {
                                xPtr[k] ^= vj[k]
                            }
                            blockMix(xPtr, yPtr, tPtr, r: r)
                            xPtr.update(from: yPtr, count: wordsPerBlock)
                        }
                    }
                }
            }
        }

        block.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            for i in 0..<wordsPerBlock {
                let w = x[i]
                raw[i * 4] = UInt8(w & 0xff)
                raw[i * 4 + 1] = UInt8((w >> 8) & 0xff)
                raw[i * 4 + 2] = UInt8((w >> 16) & 0xff)
                raw[i * 4 + 3] = UInt8((w >> 24) & 0xff)
            }
        }
    }

    @inline(__always)
    private static func blockMix(
        _ b: UnsafePointer<UInt32>,
        _ y: UnsafeMutablePointer<UInt32>,
        _ x: UnsafeMutablePointer<UInt32>,
        r: Int
    ) {
        let lastOffset = (2 * r - 1) * 16
        x.update(from: b + lastOffset, count: 16)
        for i in 0..<(2 * r) {
            let bi = b + i * 16
            for k in 0..<16 {
                x[k] ^= bi[k]
            }
            salsa208Core(x)
            let destOffset = ((i & 1) == 0 ? (i >> 1) : (r + (i >> 1))) * 16
            (y + destOffset).update(from: x, count: 16)
        }
    }

    @inline(__always)
    private static func rotl(_ v: UInt32, _ n: UInt32) -> UInt32 {
        (v << n) | (v >> (32 &- n))
    }

    @inline(__always)
    private static func salsa208Core(_ b: UnsafeMutablePointer<UInt32>) {
        var x0 = b[0], x1 = b[1], x2 = b[2], x3 = b[3]
        var x4 = b[4], x5 = b[5], x6 = b[6], x7 = b[7]
        var x8 = b[8], x9 = b[9], x10 = b[10], x11 = b[11]
        var x12 = b[12], x13 = b[13], x14 = b[14], x15 = b[15]

        for _ in 0..<4 {
            // Column round
            x4 ^= rotl(x0 &+ x12, 7);   x8 ^= rotl(x4 &+ x0, 9)
            x12 ^= rotl(x8 &+ x4, 13);   x0 ^= rotl(x12 &+ x8, 18)

            x9 ^= rotl(x5 &+ x1, 7);     x13 ^= rotl(x9 &+ x5, 9)
            x1 ^= rotl(x13 &+ x9, 13);   x5 ^= rotl(x1 &+ x13, 18)

            x14 ^= rotl(x10 &+ x6, 7);   x2 ^= rotl(x14 &+ x10, 9)
            x6 ^= rotl(x2 &+ x14, 13);   x10 ^= rotl(x6 &+ x2, 18)

            x3 ^= rotl(x15 &+ x11, 7);   x7 ^= rotl(x3 &+ x15, 9)
            x11 ^= rotl(x7 &+ x3, 13);   x15 ^= rotl(x11 &+ x7, 18)

            // Row round
            x1 ^= rotl(x0 &+ x3, 7);     x2 ^= rotl(x1 &+ x0, 9)
            x3 ^= rotl(x2 &+ x1, 13);    x0 ^= rotl(x3 &+ x2, 18)

            x6 ^= rotl(x5 &+ x4, 7);     x7 ^= rotl(x6 &+ x5, 9)
            x4 ^= rotl(x7 &+ x6, 13);    x5 ^= rotl(x4 &+ x7, 18)

            x11 ^= rotl(x10 &+ x9, 7);   x8 ^= rotl(x11 &+ x10, 9)
            x9 ^= rotl(x8 &+ x11, 13);   x10 ^= rotl(x9 &+ x8, 18)

            x12 ^= rotl(x15 &+ x14, 7);  x13 ^= rotl(x12 &+ x15, 9)
            x14 ^= rotl(x13 &+ x12, 13); x15 ^= rotl(x14 &+ x13, 18)
        }

        b[0] = b[0] &+ x0;   b[1] = b[1] &+ x1;   b[2] = b[2] &+ x2;   b[3] = b[3] &+ x3
        b[4] = b[4] &+ x4;   b[5] = b[5] &+ x5;   b[6] = b[6] &+ x6;   b[7] = b[7] &+ x7
        b[8] = b[8] &+ x8;   b[9] = b[9] &+ x9;   b[10] = b[10] &+ x10; b[11] = b[11] &+ x11
        b[12] = b[12] &+ x12; b[13] = b[13] &+ x13; b[14] = b[14] &+ x14; b[15] = b[15] &+ x15
    }
}

// MARK: - Gzip (zlib)

enum RaycastGzip {
    static func gunzip(_ data: Data, maxBytes: Int) throws -> Data {
        guard !data.isEmpty else {
            throw RaycastImportError.corruptContainer("empty gzip stream")
        }
        var stream = z_stream()
        let initStatus = inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else {
            throw RaycastImportError.corruptContainer("zlib inflateInit2 failed")
        }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 65_536
        var chunk = Data(count: chunkSize)

        let finalStatus: Int32 = try data.withUnsafeBytes { rawIn in
            guard let inBase = rawIn.bindMemory(to: Bytef.self).baseAddress else {
                throw RaycastImportError.corruptContainer("invalid input buffer")
            }
            stream.next_in = UnsafeMutablePointer(mutating: inBase)
            stream.avail_in = uInt(data.count)

            var status: Int32 = Z_OK
            repeat {
                let produced: Int = chunk.withUnsafeMutableBytes { rawOut in
                    stream.next_out = rawOut.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    if output.count + produced > maxBytes {
                        throw RaycastImportError.payloadTooLarge
                    }
                    output.append(chunk.prefix(produced))
                }
            } while status == Z_OK
            return status
        }

        guard finalStatus == Z_STREAM_END else {
            throw RaycastImportError.corruptContainer("gzip decompression failed (\(finalStatus))")
        }
        return output
    }

    static func gzip(_ data: Data) throws -> Data {
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            15 + 16,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw RaycastImportError.corruptContainer("zlib deflateInit2 failed")
        }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 65_536
        var chunk = Data(count: chunkSize)

        let finalStatus: Int32 = data.withUnsafeBytes { rawIn in
            if let inBase = rawIn.bindMemory(to: Bytef.self).baseAddress {
                stream.next_in = UnsafeMutablePointer(mutating: inBase)
                stream.avail_in = uInt(data.count)
            } else {
                stream.next_in = nil
                stream.avail_in = 0
            }
            var status: Int32 = Z_OK
            repeat {
                let produced: Int = chunk.withUnsafeMutableBytes { rawOut in
                    stream.next_out = rawOut.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    status = deflate(&stream, Z_FINISH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(chunk.prefix(produced))
                }
            } while status == Z_OK
            return status
        }

        guard finalStatus == Z_STREAM_END else {
            throw RaycastImportError.corruptContainer("gzip compression failed (\(finalStatus))")
        }
        return output
    }
}

// MARK: - RAYCFG3 Container Decoder

struct RaycastContainer: Sendable, Equatable {
    let schemaVersion: Int
    let iv: Data
    let salt: Data
    let ciphertext: Data
    let tag: Data
    let appVersion: String?
}

enum RaycastDecoder {
    static let magic = Data("RAYCFG3\n".utf8)
    static let maxHeaderBytes = 1 * 1024 * 1024
    static let maxPayloadBytes = 512 * 1024 * 1024

    static func isExport(_ data: Data) -> Bool {
        data.count >= magic.count && data.prefix(magic.count) == magic
    }

    static func isExport(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let prefix = try? handle.read(upToCount: magic.count) else { return false }
        return prefix == magic
    }

    static func parseContainer(_ data: Data) throws -> RaycastContainer {
        guard isExport(data) else {
            throw RaycastImportError.notRaycastExport
        }
        let headerLenOffset = magic.count
        guard data.count >= headerLenOffset + 4 else {
            throw RaycastImportError.corruptContainer("truncated header length")
        }
        let headerLen = Int(
            UInt32(data[headerLenOffset])
            | (UInt32(data[headerLenOffset + 1]) << 8)
            | (UInt32(data[headerLenOffset + 2]) << 16)
            | (UInt32(data[headerLenOffset + 3]) << 24)
        )
        let headerStart = headerLenOffset + 4
        let bodyStart = headerStart + headerLen
        guard headerLen > 0, bodyStart + 16 <= data.count else {
            throw RaycastImportError.corruptContainer("invalid header length or truncated body")
        }

        let compressedHeader = Data(data[headerStart..<bodyStart])
        let headerJSONData = try RaycastGzip.gunzip(compressedHeader, maxBytes: maxHeaderBytes)
        guard let headerObj = (try? JSONSerialization.jsonObject(with: headerJSONData)) as? [String: Any] else {
            throw RaycastImportError.corruptContainer("header is not a JSON object")
        }

        guard let schemaVersion = headerObj["schemaVersion"] as? Int else {
            throw RaycastImportError.corruptContainer("missing schemaVersion")
        }
        guard schemaVersion == 3 else {
            throw RaycastImportError.unsupportedSchemaVersion(schemaVersion)
        }

        let encObj = headerObj["encryption"] as? [String: Any]
        guard let ivHex = (encObj?["iv"] as? String) ?? (headerObj["iv"] as? String),
              let saltHex = (encObj?["salt"] as? String) ?? (headerObj["salt"] as? String),
              let iv = decodeHex(ivHex), iv.count == 16,
              let salt = decodeHex(saltHex), salt.count == 16 else {
            throw RaycastImportError.corruptContainer("invalid or missing 16-byte hex iv/salt")
        }

        let body = data[bodyStart...]
        let tagStart = body.endIndex - 16
        let ciphertext = Data(body[bodyStart..<tagStart])
        let tag = Data(body[tagStart..<body.endIndex])

        return RaycastContainer(
            schemaVersion: schemaVersion,
            iv: iv,
            salt: salt,
            ciphertext: ciphertext,
            tag: tag,
            appVersion: headerObj["appVersion"] as? String
        )
    }

    static func decrypt(_ container: RaycastContainer, key: Data) throws -> Data {
        guard key.count == 32 else {
            throw RaycastImportError.corruptContainer("invalid AES-256 key length")
        }
        let nonce: AES.GCM.Nonce
        let sealedBox: AES.GCM.SealedBox
        do {
            nonce = try AES.GCM.Nonce(data: container.iv)
            sealedBox = try AES.GCM.SealedBox(nonce: nonce, ciphertext: container.ciphertext, tag: container.tag)
        } catch {
            throw RaycastImportError.corruptContainer("invalid AES-GCM box")
        }

        let compressedPayload: Data
        do {
            compressedPayload = try AES.GCM.open(sealedBox, using: SymmetricKey(data: key))
        } catch CryptoKitError.authenticationFailure {
            throw RaycastImportError.wrongPassphrase
        } catch {
            throw RaycastImportError.wrongPassphrase
        }

        return try RaycastGzip.gunzip(compressedPayload, maxBytes: maxPayloadBytes)
    }

    static func decrypt(_ data: Data, passphrase: String) throws -> Data {
        let container = try parseContainer(data)
        var passData = Data(passphrase.utf8)
        defer { passData.resetBytes(in: 0..<passData.count) }
        var key = try RaycastScrypt.deriveKey(passphrase: passData, salt: container.salt, n: 16_384, r: 8, p: 1, dkLen: 32)
        defer { key.resetBytes(in: 0..<key.count) }
        return try decrypt(container, key: key)
    }

    /// Seals a synthetic RAYCFG3 container in memory (used by tests; never commits a real .rayconfig).
    static func seal(
        payload: Data,
        passphrase: String,
        iv: Data,
        salt: Data,
        schemaVersion: Int = 3
    ) throws -> Data {
        guard iv.count == 16, salt.count == 16 else {
            throw RaycastImportError.corruptContainer("iv and salt must be 16 bytes")
        }
        let headerDict: [String: Any] = [
            "schemaVersion": schemaVersion,
            "appVersion": "2.8.2",
            "encryption": [
                "iv": encodeHex(iv),
                "salt": encodeHex(salt)
            ]
        ]
        let headerJSON = try JSONSerialization.data(withJSONObject: headerDict, options: [])
        let gzHeader = try RaycastGzip.gzip(headerJSON)
        let gzPayload = try RaycastGzip.gzip(payload)

        var passData = Data(passphrase.utf8)
        defer { passData.resetBytes(in: 0..<passData.count) }
        var key = try RaycastScrypt.deriveKey(passphrase: passData, salt: salt, n: 16_384, r: 8, p: 1, dkLen: 32)
        defer { key.resetBytes(in: 0..<key.count) }

        let nonce = try AES.GCM.Nonce(data: iv)
        let sealed = try AES.GCM.seal(gzPayload, using: SymmetricKey(data: key), nonce: nonce)

        var out = Data()
        out.append(magic)
        var lenLE = UInt32(gzHeader.count).littleEndian
        withUnsafeBytes(of: &lenLE) { out.append(contentsOf: $0) }
        out.append(gzHeader)
        out.append(sealed.ciphertext)
        out.append(sealed.tag)
        return out
    }

    static func decodeHex(_ hex: String) -> Data? {
        let chars = Array(hex.utf8)
        guard chars.count % 2 == 0 else { return nil }
        var data = Data(capacity: chars.count / 2)
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): return c - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): return c - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): return c - UInt8(ascii: "A") + 10
            default: return nil
            }
        }
        var i = 0
        while i < chars.count {
            guard let hi = nibble(chars[i]), let lo = nibble(chars[i + 1]) else { return nil }
            data.append((hi << 4) | lo)
            i += 2
        }
        return data
    }

    static func encodeHex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Raycast Clipboard Importer

struct RaycastClipboardImporter: Sendable {
    let sourceURL: URL
    private let passphrase: String
    let database: ClipboardDatabase
    let options: PasteImportOptions

    init(
        sourceURL: URL,
        passphrase: String,
        database: ClipboardDatabase = .shared,
        options: PasteImportOptions = .current()
    ) {
        self.sourceURL = sourceURL
        self.passphrase = passphrase
        self.database = database
        self.options = options
    }

    func runAsync(
        dryRun: Bool,
        cancellation: PasteImportCancellation? = nil,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> PasteImportReport {
        try await Task.detached(priority: .userInitiated) {
            try run(dryRun: dryRun, cancellation: cancellation, progress: progress)
        }.value
    }

    func run(
        dryRun: Bool,
        cancellation: PasteImportCancellation? = nil,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) throws -> PasteImportReport {
        let fm = FileManager.default
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        guard fm.fileExists(atPath: sourceURL.path) else {
            throw RaycastImportError.notFound
        }
        let fileData: Data
        do {
            fileData = try Data(contentsOf: sourceURL)
        } catch {
            throw RaycastImportError.inaccessible
        }

        let payloadData = try RaycastDecoder.decrypt(fileData, passphrase: passphrase)
        return try importPayloadJSON(payloadData, dryRun: dryRun, cancellation: cancellation, progress: progress)
    }

    func importPayloadJSON(
        _ payloadData: Data,
        dryRun: Bool,
        cancellation: PasteImportCancellation? = nil,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) throws -> PasteImportReport {
        guard let root = (try? JSONSerialization.jsonObject(with: payloadData)) as? [String: Any] else {
            throw RaycastImportError.invalidPayload
        }

        let rawRecords = Self.extractRecords(from: root)
        let sortedRecords = rawRecords.sorted { lhs, rhs in
            let lDate = Self.parseDate(lhs) ?? .distantPast
            let rDate = Self.parseDate(rhs) ?? .distantPast
            return lDate < rDate
        }

        var report = PasteImportReport()
        report.total = sortedRecords.count
        var state = try database.importState()
        let excluded = options.excludedTypes
        let cutoff = options.retentionDays > 0
            ? Date().addingTimeInterval(-Double(options.retentionDays) * 86_400)
            : nil

        progress?(0, sortedRecords.count)

        for (index, record) in sortedRecords.enumerated() {
            if cancellation?.isCancelled == true {
                report.cancelled = true
                break
            }
            defer { progress?(index + 1, sortedRecords.count) }

            try autoreleasepool {
                if options.ignoreSensitive, Self.isMarkedSecret(record) {
                    report.skippedSecret += 1
                    return
                }

                let sourceApp = Self.resolveSourceApp(from: record)
                let ignored = options.ignoredApps.contains { app in
                    if !sourceApp.bundleID.isEmpty, app.bundleIdentifier == sourceApp.bundleID { return true }
                    guard !sourceApp.path.isEmpty, !app.path.isEmpty else { return false }
                    return URL(fileURLWithPath: sourceApp.path).standardizedFileURL.path
                        == URL(fileURLWithPath: app.path).standardizedFileURL.path
                }
                if ignored {
                    report.skippedIgnoredApp += 1
                    return
                }
                if options.ignoreSensitive, !sourceApp.bundleID.isEmpty,
                   ClipboardIgnoredApp.builtInPasswordManagerBundleIDs.contains(sourceApp.bundleID) {
                    report.skippedSecret += 1
                    return
                }

                let (entries, types, missingImageFile) = Self.extractEntries(from: record)
                if !types.isDisjoint(with: excluded) {
                    report.skippedSecret += 1
                    return
                }

                guard let date = Self.parseDate(record) else {
                    report.unreadable += 1
                    report.unreadableReasons[PasteRecordError.missingTimestamp.rawValue, default: 0] += 1
                    return
                }

                let decoded = PasteDecodedRecord(items: entries.isEmpty ? [] : [entries], types: types)
                guard let converted = PasteClipboardImporter.convert(decoded, source: sourceApp) else {
                    if missingImageFile {
                        report.missingFiles += 1
                    } else {
                        report.unreadable += 1
                        report.unreadableReasons[PasteRecordError.empty.rawValue, default: 0] += 1
                    }
                    return
                }

                let isPinned = Self.parsePinned(record)
                let cleanedTitle = Self.parseTitle(record)
                let metadata = ClipboardDatabase.ImportMetadata(
                    createdAt: date,
                    pinned: isPinned,
                    categoryTag: "",
                    customTitle: cleanedTitle
                )

                let previous = state[converted.payload.uniqueHash]
                let outcome: ClipboardDatabase.ImportOutcome
                let becamePinned: Bool
                if dryRun {
                    outcome = ClipboardDatabase.planImport(hash: converted.payload.uniqueHash, metadata: metadata, state: &state)
                    becamePinned = isPinned && (previous == nil || previous?.pinned == false)
                } else {
                    let result = try database.insertImported(converted.payload, metadata: metadata)
                    outcome = result.outcome
                    state[converted.payload.uniqueHash] = result.state
                    becamePinned = result.becamePinned
                }

                if becamePinned { report.pinned += 1 }
                if converted.missingFile || missingImageFile { report.missingFiles += 1 }
                if converted.recoveredImage { report.recoveredImages += 1 }

                switch outcome {
                case .inserted:
                    report.imported += 1
                    report.kinds[converted.payload.kind.rawValue, default: 0] += 1
                    if !cleanedTitle.isEmpty { report.titled += 1 }
                    if let cutoff, !isPinned, date < cutoff {
                        report.beyondRetention += 1
                    }
                case .duplicate(let changed):
                    report.alreadyPresent += 1
                    if changed { report.updatedExisting += 1 }
                }
            }
        }

        return report
    }

    // MARK: - JSON Extraction Helpers

    private static func extractRecords(from root: [String: Any]) -> [[String: Any]] {
        if let arr = root["clipboardHistory"] as? [[String: Any]] {
            return arr
        }
        if let container = root["clipboardHistory"] as? [String: Any] {
            for key in ["items", "records", "entries", "clipboardHistoryRecords", "history"] {
                if let arr = container[key] as? [[String: Any]] {
                    return arr
                }
            }
        }
        if let builtin = root["builtin_package_clipboardHistory"] as? [String: Any],
           let arr = builtin["clipboardHistoryRecords"] as? [[String: Any]] {
            return arr
        }
        return []
    }

    private static func isMarkedSecret(_ record: [String: Any]) -> Bool {
        if (record["concealed"] as? Bool) == true { return true }
        if (record["sensitive"] as? Bool) == true { return true }
        if (record["isSensitive"] as? Bool) == true { return true }
        return false
    }

    private static func parsePinned(_ record: [String: Any]) -> Bool {
        for key in ["pinned", "isPinned", "favorited", "favorite", "isFavorite"] {
            if let b = record[key] as? Bool { return b }
        }
        return false
    }

    private static func parseTitle(_ record: [String: Any]) -> String {
        for key in ["title", "name", "customTitle"] {
            if let s = record[key] as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return ""
    }

    private static func parseDate(_ record: [String: Any]) -> Date? {
        for key in ["createdAt", "lastCopiedAt", "copiedAt", "timestamp", "date"] {
            guard let raw = record[key] else { continue }
            if let str = raw as? String, let d = parseISO8601(str) {
                return d
            }
            if let num = raw as? Double, num.isFinite {
                if num > 1_000_000_000_000 { return Date(timeIntervalSince1970: num / 1000.0) }
                return PasteClipboardImporter.date(from: num)
            }
            if let num = raw as? Int {
                let d = Double(num)
                if d > 1_000_000_000_000 { return Date(timeIntervalSince1970: d / 1000.0) }
                return PasteClipboardImporter.date(from: d)
            }
        }
        return nil
    }

    private static func parseISO8601(_ str: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: str) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: str)
    }

    private static func resolveSourceApp(from record: [String: Any]) -> PasteClipboardImporter.Source {
        if let appDict = (record["application"] as? [String: Any]) ?? (record["sourceApplication"] as? [String: Any]) {
            let path = (appDict["path"] as? String) ?? (appDict["applicationPath"] as? String) ?? ""
            let bundleID = (appDict["bundleId"] as? String) ?? (appDict["bundleIdentifier"] as? String) ?? ""
            let name = (appDict["name"] as? String) ?? ""
            if !path.isEmpty {
                let resolved = MaccyClipboardImporter.resolveSourceApp(path)
                return PasteClipboardImporter.Source(
                    name: name.isEmpty ? resolved.name : name,
                    bundleID: bundleID.isEmpty ? resolved.bundleID : bundleID,
                    path: path
                )
            }
            if !bundleID.isEmpty {
                let resolved = MaccyClipboardImporter.resolveSourceApp(bundleID)
                return PasteClipboardImporter.Source(
                    name: name.isEmpty ? resolved.name : name,
                    bundleID: bundleID,
                    path: resolved.path
                )
            }
            return PasteClipboardImporter.Source(name: name, bundleID: "", path: "")
        }

        for key in ["applicationPath", "application", "sourceApp", "sourceApplication", "appPath"] {
            if let s = record[key] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return MaccyClipboardImporter.resolveSourceApp(s.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return PasteClipboardImporter.Source(name: "", bundleID: "", path: "")
    }

    private static func extractEntries(from record: [String: Any]) -> (entries: [PasteboardImportedEntry], types: Set<String>, missingImageFile: Bool) {
        var entries: [PasteboardImportedEntry] = []
        var types = Set<String>()
        var missingImageFile = false
        let fm = FileManager.default

        // 1. Nested representations (Raycast v2.x format: array of representation objects or dictionary)
        if let reps = record["representations"] as? [[String: Any]] {
            for rep in reps {
                let rawType = (rep["type"] as? String) ?? (rep["mimeType"] as? String) ?? (rep["uti"] as? String) ?? ""
                let uti = normalizeType(rawType)
                if !uti.isEmpty { types.insert(uti) }

                if isImageType(rawType) || isImageType(uti) {
                    if let path = (rep["filePath"] as? String) ?? (rep["path"] as? String), !path.isEmpty {
                        if fm.fileExists(atPath: path), let data = try? Data(contentsOf: URL(fileURLWithPath: path)), !data.isEmpty {
                            entries.append(PasteboardImportedEntry(uti: uti.isEmpty ? "public.png" : uti, data: data))
                        } else {
                            missingImageFile = true
                        }
                    } else if let b64 = (rep["data"] as? String) ?? (rep["base64"] as? String) ?? (rep["value"] as? String),
                              let data = Data(base64Encoded: b64), !data.isEmpty {
                        entries.append(PasteboardImportedEntry(uti: uti.isEmpty ? "public.png" : uti, data: data))
                    }
                    continue
                }

                if uti == "public.file-url" {
                    if let path = (rep["filePath"] as? String) ?? (rep["path"] as? String) ?? (rep["value"] as? String), !path.isEmpty {
                        let urlStr = path.hasPrefix("file://") ? path : URL(fileURLWithPath: path).absoluteString
                        entries.append(PasteboardImportedEntry(uti: "public.file-url", data: Data(urlStr.utf8)))
                    }
                    continue
                }

                if let text = (rep["text"] as? String) ?? (rep["value"] as? String) ?? (rep["content"] as? String), !text.isEmpty {
                    let targetUTI = uti.isEmpty ? "public.utf8-plain-text" : uti
                    entries.append(PasteboardImportedEntry(uti: targetUTI, data: Data(text.utf8)))
                } else if let b64 = rep["data"] as? String, let data = Data(base64Encoded: b64), !data.isEmpty {
                    let targetUTI = uti.isEmpty ? "public.utf8-plain-text" : uti
                    entries.append(PasteboardImportedEntry(uti: targetUTI, data: data))
                }
            }
        } else if let repDict = record["representations"] as? [String: Any] {
            for (rawType, rawVal) in repDict {
                let uti = normalizeType(rawType)
                if !uti.isEmpty { types.insert(uti) }
                if let nested = rawVal as? [String: Any] {
                    if isImageType(rawType) || isImageType(uti) {
                        if let path = (nested["filePath"] as? String) ?? (nested["path"] as? String), !path.isEmpty {
                            if fm.fileExists(atPath: path), let data = try? Data(contentsOf: URL(fileURLWithPath: path)), !data.isEmpty {
                                entries.append(PasteboardImportedEntry(uti: uti.isEmpty ? "public.png" : uti, data: data))
                            } else {
                                missingImageFile = true
                            }
                        } else if let b64 = (nested["data"] as? String) ?? (nested["base64"] as? String),
                                  let data = Data(base64Encoded: b64), !data.isEmpty {
                            entries.append(PasteboardImportedEntry(uti: uti.isEmpty ? "public.png" : uti, data: data))
                        }
                    } else if let text = (nested["text"] as? String) ?? (nested["value"] as? String), !text.isEmpty {
                        entries.append(PasteboardImportedEntry(uti: uti.isEmpty ? "public.utf8-plain-text" : uti, data: Data(text.utf8)))
                    }
                } else if let str = rawVal as? String, !str.isEmpty {
                    if isImageType(rawType) || isImageType(uti) {
                        if str.hasPrefix("/") {
                            if fm.fileExists(atPath: str), let data = try? Data(contentsOf: URL(fileURLWithPath: str)), !data.isEmpty {
                                entries.append(PasteboardImportedEntry(uti: uti.isEmpty ? "public.png" : uti, data: data))
                            } else {
                                missingImageFile = true
                            }
                        } else if let data = Data(base64Encoded: str), !data.isEmpty {
                            entries.append(PasteboardImportedEntry(uti: uti.isEmpty ? "public.png" : uti, data: data))
                        }
                    } else {
                        entries.append(PasteboardImportedEntry(uti: uti.isEmpty ? "public.utf8-plain-text" : uti, data: Data(str.utf8)))
                    }
                }
            }
        }

        // 2. Flat fields fallback (category / text / filePath / files / imageBase64)
        let category = ((record["category"] as? String) ?? (record["kind"] as? String) ?? (record["type"] as? String) ?? "").lowercased()

        if entries.isEmpty {
            if category == "image" {
                if let b64 = (record["imageBase64"] as? String) ?? (record["imageData"] as? String),
                   let data = Data(base64Encoded: b64), !data.isEmpty {
                    types.insert("public.png")
                    entries.append(PasteboardImportedEntry(uti: "public.png", data: data))
                } else if let path = (record["filePath"] as? String) ?? (record["path"] as? String), !path.isEmpty {
                    if fm.fileExists(atPath: path), let data = try? Data(contentsOf: URL(fileURLWithPath: path)), !data.isEmpty {
                        let imgUTI = imageUTIForExtension(URL(fileURLWithPath: path).pathExtension)
                        types.insert(imgUTI)
                        entries.append(PasteboardImportedEntry(uti: imgUTI, data: data))
                    } else {
                        missingImageFile = true
                    }
                }
            } else if category == "file" || category == "files" {
                if let paths = record["files"] as? [String], !paths.isEmpty {
                    types.insert("public.file-url")
                    for p in paths where !p.isEmpty {
                        let urlStr = p.hasPrefix("file://") ? p : URL(fileURLWithPath: p).absoluteString
                        entries.append(PasteboardImportedEntry(uti: "public.file-url", data: Data(urlStr.utf8)))
                    }
                } else if let path = (record["filePath"] as? String) ?? (record["file"] as? String) ?? (record["path"] as? String), !path.isEmpty {
                    types.insert("public.file-url")
                    let urlStr = path.hasPrefix("file://") ? path : URL(fileURLWithPath: path).absoluteString
                    entries.append(PasteboardImportedEntry(uti: "public.file-url", data: Data(urlStr.utf8)))
                }
            }

            if entries.isEmpty,
               let text = (record["text"] as? String) ?? (record["value"] as? String) ?? (record["content"] as? String),
               !text.isEmpty {
                types.insert("public.utf8-plain-text")
                entries.append(PasteboardImportedEntry(uti: "public.utf8-plain-text", data: Data(text.utf8)))
            }
        }

        return (entries, types, missingImageFile)
    }

    private static func normalizeType(_ raw: String) -> String {
        switch raw.lowercased() {
        case "text/plain", "plain-text", "text", "string":
            return "public.utf8-plain-text"
        case "text/rtf", "application/rtf", "rtf":
            return "public.rtf"
        case "text/html", "html":
            return "public.html"
        case "text/uri-list", "file", "file-url":
            return "public.file-url"
        case "image/png", "png":
            return "public.png"
        case "image/jpeg", "image/jpg", "jpeg", "jpg":
            return "public.jpeg"
        case "image/tiff", "tiff":
            return "public.tiff"
        case "image/heic", "heic":
            return "public.heic"
        case "image/heif", "heif":
            return "public.heif"
        case "image/webp", "webp":
            return "org.webmproject.webp"
        case "image/gif", "gif":
            return "com.compuserve.gif"
        default:
            return raw
        }
    }

    private static func isImageType(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        if lower.hasPrefix("image/") { return true }
        return PasteRecordDecoder.imageTypes.contains(lower)
    }

    private static func imageUTIForExtension(_ ext: String) -> String {
        switch ext.lowercased() {
        case "jpg", "jpeg": return "public.jpeg"
        case "tif", "tiff": return "public.tiff"
        case "heic": return "public.heic"
        case "heif": return "public.heif"
        case "webp": return "org.webmproject.webp"
        case "gif": return "com.compuserve.gif"
        case "bmp": return "com.microsoft.bmp"
        default: return "public.png"
        }
    }
}
