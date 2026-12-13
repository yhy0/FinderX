import AppKit
import AVFoundation
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum MediaImageFormat: String {
    case png
    case jpeg
    case heic
    case tiff

    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .tiff: return "tiff"
        }
    }

    var utType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .tiff: return .tiff
        }
    }

    var displayName: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .tiff: return "TIFF"
        }
    }
}

enum MediaQuickAction {
    case convertImage(MediaImageFormat)
    case compressImageStandard
    case compressImageCompact
    case stripImageMetadata
    case imagesToPDF
    case mergePDFs
    case pdfToPNGs
    case compressPDF
    case extractAudioM4A
    case compressVideo720p

    var menuTitle: String {
        switch self {
        case .convertImage(let fmt):
            return L("转换为 \(fmt.displayName)", "Convert to \(fmt.displayName)")
        case .compressImageStandard:
            return L("智能压缩图片（保留尺寸）", "Compress Image (Keep Size)")
        case .compressImageCompact:
            return L("轻量化压缩图片（长边 ≤ 1920px）", "Compact Image (Max 1920px)")
        case .stripImageMetadata:
            return L("清除 EXIF / GPS 隐私元数据", "Strip EXIF / GPS Metadata")
        case .imagesToPDF:
            return L("合并为单个 PDF", "Combine into Single PDF")
        case .mergePDFs:
            return L("合并所选 PDF", "Merge Selected PDFs")
        case .pdfToPNGs:
            return L("逐页导出为 PNG 图片", "Export Pages as PNGs")
        case .compressPDF:
            return L("压缩 PDF（图片/扫描件轻量化）", "Compress PDF (Rasterized Copy)")
        case .extractAudioM4A:
            return L("提取音频 (.m4a)", "Extract Audio (.m4a)")
        case .compressVideo720p:
            return L("快速压缩视频为 720p (.mp4)", "Compress Video to 720p (.mp4)")
        }
    }

    var symbolName: String {
        switch self {
        case .convertImage: return "photo.on.rectangle.angled"
        case .compressImageStandard, .compressImageCompact: return "arrow.down.right.and.arrow.up.left"
        case .stripImageMetadata: return "hand.raised.slash"
        case .imagesToPDF, .mergePDFs: return "doc.richtext"
        case .pdfToPNGs: return "photo.stack"
        case .compressPDF: return "doc.zipper"
        case .extractAudioM4A: return "waveform"
        case .compressVideo720p: return "film"
        }
    }
}

struct MediaQuickActionResult {
    let outputURLs: [URL]
    let inputTotalBytes: Int64
    let outputTotalBytes: Int64
    let failedCount: Int
    let isCompressionAction: Bool

    var summaryText: String {
        if outputURLs.isEmpty {
            return L("媒体处理未生成文件，请检查源格式或权限。", "Media action produced no output.")
        }
        let countStr = L("已生成 \(outputURLs.count) 项", "Created \(outputURLs.count) item(s)")
        var parts = [countStr]
        if inputTotalBytes > 0 && outputTotalBytes > 0 {
            if outputTotalBytes < inputTotalBytes {
                let saved = Int(round((1.0 - Double(outputTotalBytes) / Double(inputTotalBytes)) * 100))
                if saved >= 1 {
                    parts.append(L("体积减少 \(saved)%", "\(saved)% smaller"))
                }
            } else if isCompressionAction {
                parts.append(L("体积未减小（源文件已高度压缩或为纯文字）", "Size not reduced"))
            }
        }
        if failedCount > 0 {
            parts.append(L("\(failedCount) 项失败", "\(failedCount) failed"))
        }
        return parts.joined(separator: " · ")
    }
}

enum MediaQuickActionService {
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif", "bmp", "gif", "avif"
    ]
    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "qt"
    ]

    static func isImage(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    static func isPDF(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "pdf"
    }

    static func isVideo(_ url: URL) -> Bool {
        videoExtensions.contains(url.pathExtension.lowercased())
    }

    /// Returns grouped available quick media actions for the selected file URLs.
    static func availableActions(for urls: [URL]) -> [[MediaQuickAction]] {
        let files = urls.filter { url in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
        }
        guard !files.isEmpty else { return [] }

        let images = files.filter(isImage)
        let pdfs = files.filter(isPDF)
        let videos = files.filter(isVideo)

        var groups: [[MediaQuickAction]] = []

        if !images.isEmpty && images.count == files.count {
            groups.append([
                .convertImage(.png),
                .convertImage(.jpeg),
                .convertImage(.heic),
                .convertImage(.tiff)
            ])
            groups.append([
                .compressImageStandard,
                .compressImageCompact,
                .stripImageMetadata
            ])
            groups.append([.imagesToPDF])
        } else if !pdfs.isEmpty && pdfs.count == files.count {
            var pdfGroup: [MediaQuickAction] = []
            if pdfs.count >= 2 {
                pdfGroup.append(.mergePDFs)
            }
            pdfGroup.append(.compressPDF)
            pdfGroup.append(.pdfToPNGs)
            groups.append(pdfGroup)
        } else if !videos.isEmpty && videos.count == files.count {
            groups.append([
                .extractAudioM4A,
                .compressVideo720p
            ])
        }

        return groups
    }

    /// Executes the selected media quick action off the main thread and displays a lightweight HUD.
    @MainActor
    static func run(action: MediaQuickAction, on urls: [URL], onComplete: (([URL]) -> Void)? = nil) {
        let hud = MediaActionToastHUD.shared
        hud.showProgress(L("正在处理：\(action.menuTitle)…", "Processing: \(action.menuTitle)…"))

        Task {
            let result = await execute(action: action, urls: urls)
            hud.showCompletion(result.summaryText, isError: result.outputURLs.isEmpty)
            if !result.outputURLs.isEmpty {
                onComplete?(result.outputURLs)
            }
        }
    }

    private static func execute(action: MediaQuickAction, urls: [URL]) async -> MediaQuickActionResult {
        switch action {
        case .extractAudioM4A:
            return await runAVExport(urls: urls, preset: AVAssetExportPresetAppleM4A, fileType: .m4a, suffix: "_audio", ext: "m4a")
        case .compressVideo720p:
            return await runAVExport(urls: urls, preset: AVAssetExportPreset1280x720, fileType: .mp4, suffix: "_720p", ext: "mp4")
        default:
            return await Task.detached(priority: .userInitiated) {
                executeSync(action: action, urls: urls)
            }.value
        }
    }

    private static func executeSync(action: MediaQuickAction, urls: [URL]) -> MediaQuickActionResult {
        let inputBytes = urls.reduce(Int64(0)) { $0 + fileSize(of: $1) }
        var outputs: [URL] = []
        var failed = 0

        switch action {
        case .convertImage(let format):
            for url in urls {
                if let out = convertImage(url, to: format) {
                    outputs.append(out)
                } else {
                    failed += 1
                }
            }

        case .compressImageStandard:
            for url in urls {
                if let out = compressImage(url, quality: 0.75, maxPixelDimension: nil, suffix: "_compressed") {
                    outputs.append(out)
                } else {
                    failed += 1
                }
            }

        case .compressImageCompact:
            for url in urls {
                if let out = compressImage(url, quality: 0.72, maxPixelDimension: 1920, suffix: "_compact") {
                    outputs.append(out)
                } else {
                    failed += 1
                }
            }

        case .stripImageMetadata:
            for url in urls {
                if let out = stripMetadata(from: url) {
                    outputs.append(out)
                } else {
                    failed += 1
                }
            }

        case .imagesToPDF:
            if let out = combineImagesToPDF(urls) {
                outputs.append(out)
            } else {
                failed += 1
            }

        case .mergePDFs:
            if let out = mergePDFs(urls) {
                outputs.append(out)
            } else {
                failed += 1
            }

        case .pdfToPNGs:
            for url in urls {
                if let folder = exportPDFToPNGs(url) {
                    outputs.append(folder)
                } else {
                    failed += 1
                }
            }

        case .compressPDF:
            for url in urls {
                if let out = compressPDF(url) {
                    outputs.append(out)
                } else {
                    failed += 1
                }
            }

        case .extractAudioM4A, .compressVideo720p:
            break
        }

        let outputBytes = outputs.reduce(Int64(0)) { $0 + fileSize(of: $1) }
        let isCompression: Bool
        switch action {
        case .compressImageStandard, .compressImageCompact, .compressPDF, .compressVideo720p:
            isCompression = true
        default:
            isCompression = false
        }
        return MediaQuickActionResult(
            outputURLs: outputs,
            inputTotalBytes: inputBytes,
            outputTotalBytes: outputBytes,
            failedCount: failed,
            isCompressionAction: isCompression
        )
    }

    // MARK: - ImageIO Operations

    private static func imageHasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            return true
        }
    }

    private static func flattenOntoWhiteBackground(_ image: CGImage) -> CGImage {
        guard imageHasAlpha(image) else { return image }
        let w = image.width
        let h = image.height
        guard w > 0, h > 0,
              let ctx = CGContext(
                data: nil,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            return image
        }
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    private static func convertImage(_ sourceURL: URL, to format: MediaImageFormat) -> URL? {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let rawImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let cgImage = (format == .jpeg) ? flattenOntoWhiteBackground(rawImage) : rawImage
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let destDir = sourceURL.deletingLastPathComponent()
        let destURL = uniqueURL(in: destDir, baseName: baseName, ext: format.fileExtension)

        guard let dest = CGImageDestinationCreateWithURL(destURL as CFURL, format.utType.identifier as CFString, 1, nil) else {
            return nil
        }

        var options: [CFString: Any] = [:]
        if format == .jpeg {
            options[kCGImageDestinationLossyCompressionQuality] = 0.85
        } else if format == .heic {
            options[kCGImageDestinationLossyCompressionQuality] = 0.82
        }
        // Preserve orientation if present
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let orientation = props[kCGImagePropertyOrientation] {
            options[kCGImagePropertyOrientation] = orientation
        }

        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        return CGImageDestinationFinalize(dest) ? destURL : nil
    }

    private static func compressImage(_ sourceURL: URL, quality: CGFloat, maxPixelDimension: CGFloat?, suffix: String) -> URL? {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else { return nil }

        let cgImage: CGImage?
        if let maxDim = maxPixelDimension {
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxDim)
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
        } else {
            cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let rawImage = cgImage else { return nil }

        let ext = sourceURL.pathExtension.lowercased()
        let hasAlpha = imageHasAlpha(rawImage)
        let outFormat: MediaImageFormat
        if ext == "heic" || ext == "heif" {
            outFormat = .heic
        } else if hasAlpha && maxPixelDimension != nil && (ext == "png" || ext == "webp") {
            outFormat = .png
        } else {
            outFormat = .jpeg
        }
        let finalImage = (outFormat == .jpeg) ? flattenOntoWhiteBackground(rawImage) : rawImage
        let baseName = sourceURL.deletingPathExtension().lastPathComponent + suffix
        let destURL = uniqueURL(in: sourceURL.deletingLastPathComponent(), baseName: baseName, ext: outFormat.fileExtension)

        guard let dest = CGImageDestinationCreateWithURL(destURL as CFURL, outFormat.utType.identifier as CFString, 1, nil) else {
            return nil
        }
        var options: [CFString: Any] = [:]
        if outFormat == .jpeg || outFormat == .heic {
            options[kCGImageDestinationLossyCompressionQuality] = quality
        }
        if maxPixelDimension == nil,
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let orientation = props[kCGImagePropertyOrientation] {
            options[kCGImagePropertyOrientation] = orientation
        }
        CGImageDestinationAddImage(dest, finalImage, options as CFDictionary)
        return CGImageDestinationFinalize(dest) ? destURL : nil
    }

    private static func stripMetadata(from sourceURL: URL) -> URL? {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let ext = sourceURL.pathExtension.lowercased()
        let outFormat: MediaImageFormat
        switch ext {
        case "png": outFormat = .png
        case "heic", "heif": outFormat = .heic
        case "tiff", "tif": outFormat = .tiff
        default: outFormat = .jpeg
        }

        let baseName = sourceURL.deletingPathExtension().lastPathComponent + "_clean"
        let destURL = uniqueURL(in: sourceURL.deletingLastPathComponent(), baseName: baseName, ext: outFormat.fileExtension)
        guard let dest = CGImageDestinationCreateWithURL(destURL as CFURL, outFormat.utType.identifier as CFString, 1, nil) else {
            return nil
        }

        // Write only pixels + orientation + quality (omit EXIF, GPS, IPTC, TIFF camera tags)
        var options: [CFString: Any] = [:]
        if outFormat == .jpeg || outFormat == .heic {
            options[kCGImageDestinationLossyCompressionQuality] = 0.90
        }
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let orientation = props[kCGImagePropertyOrientation] {
            options[kCGImagePropertyOrientation] = orientation
        }
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        return CGImageDestinationFinalize(dest) ? destURL : nil
    }

    // MARK: - PDFKit Operations

    private static func combineImagesToPDF(_ urls: [URL]) -> URL? {
        guard let first = urls.first else { return nil }
        let pdf = PDFDocument()
        var pageIndex = 0
        for url in urls {
            guard let img = NSImage(contentsOf: url),
                  let page = PDFPage(image: img) else { continue }
            pdf.insert(page, at: pageIndex)
            pageIndex += 1
        }
        guard pageIndex > 0 else { return nil }
        let baseName = urls.count == 1
            ? first.deletingPathExtension().lastPathComponent
            : "\(first.deletingPathExtension().lastPathComponent)_combined"
        let destURL = uniqueURL(in: first.deletingLastPathComponent(), baseName: baseName, ext: "pdf")
        return pdf.write(to: destURL) ? destURL : nil
    }

    private static func mergePDFs(_ urls: [URL]) -> URL? {
        guard let first = urls.first, urls.count >= 2 else { return nil }
        let merged = PDFDocument()
        var cursor = 0
        for url in urls {
            guard let doc = PDFDocument(url: url) else { continue }
            for idx in 0..<doc.pageCount {
                if let page = doc.page(at: idx) {
                    merged.insert(page, at: cursor)
                    cursor += 1
                }
            }
        }
        guard cursor > 0 else { return nil }
        let baseName = "\(first.deletingPathExtension().lastPathComponent)_merged"
        let destURL = uniqueURL(in: first.deletingLastPathComponent(), baseName: baseName, ext: "pdf")
        return merged.write(to: destURL) ? destURL : nil
    }

    private static func exportPDFToPNGs(_ pdfURL: URL) -> URL? {
        guard let doc = PDFDocument(url: pdfURL), doc.pageCount > 0 else { return nil }
        let folderBase = "\(pdfURL.deletingPathExtension().lastPathComponent)_pages"
        let outDir = uniqueDirectoryURL(in: pdfURL.deletingLastPathComponent(), baseName: folderBase)
        do {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        } catch {
            return nil
        }

        let scale: CGFloat = 2.0
        var exported = 0
        for idx in 0..<doc.pageCount {
            autoreleasepool {
                guard let page = doc.page(at: idx) else { return }
                let box = page.bounds(for: .mediaBox)
                let w = max(1, Int(ceil(box.width * scale)))
                let h = max(1, Int(ceil(box.height * scale)))
                guard let ctx = CGContext(
                    data: nil,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return }

                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                ctx.scaleBy(x: scale, y: scale)
                ctx.translateBy(x: -box.origin.x, y: -box.origin.y)
                page.draw(with: .mediaBox, to: ctx)

                guard let cgImg = ctx.makeImage() else { return }
                let pageFile = outDir.appendingPathComponent(String(format: "page_%03d.png", idx + 1))
                if let dest = CGImageDestinationCreateWithURL(pageFile as CFURL, UTType.png.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, cgImg, nil)
                    if CGImageDestinationFinalize(dest) {
                        exported += 1
                    }
                }
            }
        }
        return exported > 0 ? outDir : nil
    }

    private static func compressPDF(_ pdfURL: URL) -> URL? {
        guard let doc = PDFDocument(url: pdfURL), doc.pageCount > 0 else { return nil }
        let baseName = "\(pdfURL.deletingPathExtension().lastPathComponent)_compressed"
        let destURL = uniqueURL(in: pdfURL.deletingLastPathComponent(), baseName: baseName, ext: "pdf")

        let outDoc = PDFDocument()
        let scale: CGFloat = 150.0 / 72.0 // 150 DPI crisp screen/print balance
        var added = 0
        for idx in 0..<doc.pageCount {
            autoreleasepool {
                guard let page = doc.page(at: idx) else { return }
                let box = page.bounds(for: .mediaBox)
                let w = max(1, Int(ceil(box.width * scale)))
                let h = max(1, Int(ceil(box.height * scale)))
                guard let ctx = CGContext(
                    data: nil,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                ) else { return }

                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                ctx.scaleBy(x: scale, y: scale)
                ctx.translateBy(x: -box.origin.x, y: -box.origin.y)
                page.draw(with: .mediaBox, to: ctx)

                guard let cgImg = ctx.makeImage() else { return }
                let jpegData = NSMutableData()
                guard let imgDest = CGImageDestinationCreateWithData(jpegData as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
                    return
                }
                CGImageDestinationAddImage(imgDest, cgImg, [kCGImageDestinationLossyCompressionQuality: 0.65] as CFDictionary)
                guard CGImageDestinationFinalize(imgDest),
                      let nsImg = NSImage(data: jpegData as Data),
                      let outPage = PDFPage(image: nsImg) else {
                    return
                }
                outDoc.insert(outPage, at: added)
                added += 1
            }
        }
        guard added > 0 else { return nil }
        return outDoc.write(to: destURL) ? destURL : nil
    }

    // MARK: - AVFoundation Operations

    private static func runAVExport(
        urls: [URL],
        preset: String,
        fileType: AVFileType,
        suffix: String,
        ext: String
    ) async -> MediaQuickActionResult {
        let inputBytes = urls.reduce(Int64(0)) { $0 + fileSize(of: $1) }
        var outputs: [URL] = []
        var failed = 0

        for url in urls {
            let asset = AVURLAsset(url: url)
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
                failed += 1
                continue
            }
            let baseName = url.deletingPathExtension().lastPathComponent + suffix
            let destURL = uniqueURL(in: url.deletingLastPathComponent(), baseName: baseName, ext: ext)
            session.outputURL = destURL
            session.outputFileType = fileType
            session.shouldOptimizeForNetworkUse = true

            await withCheckedContinuation { continuation in
                session.exportAsynchronously {
                    continuation.resume()
                }
            }
            if session.status == .completed {
                outputs.append(destURL)
            } else {
                try? FileManager.default.removeItem(at: destURL)
                failed += 1
            }
        }

        let outputBytes = outputs.reduce(Int64(0)) { $0 + fileSize(of: $1) }
        return MediaQuickActionResult(
            outputURLs: outputs,
            inputTotalBytes: inputBytes,
            outputTotalBytes: outputBytes,
            failedCount: failed,
            isCompressionAction: (preset == AVAssetExportPreset1280x720)
        )
    }

    // MARK: - Helpers

    private static func uniqueURL(in dir: URL, baseName: String, ext: String) -> URL {
        let fm = FileManager.default
        var candidate = dir.appendingPathComponent("\(baseName).\(ext)")
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(baseName) \(counter).\(ext)")
            counter += 1
        }
        return candidate
    }

    private static func uniqueDirectoryURL(in dir: URL, baseName: String) -> URL {
        let fm = FileManager.default
        var candidate = dir.appendingPathComponent(baseName, isDirectory: true)
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(baseName) \(counter)", isDirectory: true)
            counter += 1
        }
        return candidate
    }

    private static func fileSize(of url: URL) -> Int64 {
        let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        if vals?.isDirectory == true { return 0 }
        return Int64(vals?.fileSize ?? 0)
    }
}

// MARK: - Lightweight Floating Toast HUD for Inline Media Actions

@MainActor
private final class MediaActionToastHUD {
    static let shared = MediaActionToastHUD()

    private var panel: NSPanel?
    private let iconView = NSImageView()
    private let spinner = NSProgressIndicator()
    private let textLabel = NSTextField(labelWithString: "")
    private var dismissWorkItem: DispatchWorkItem?
    private var activeTaskCount = 0

    private init() {}

    func showProgress(_ text: String) {
        activeTaskCount += 1
        dismissWorkItem?.cancel()
        ensurePanel()
        iconView.isHidden = true
        spinner.isHidden = false
        spinner.startAnimation(nil)
        textLabel.stringValue = text
        textLabel.textColor = .labelColor
        presentPanel()
    }

    func showCompletion(_ text: String, isError: Bool) {
        activeTaskCount = max(0, activeTaskCount - 1)
        dismissWorkItem?.cancel()
        ensurePanel()
        if activeTaskCount > 0 {
            spinner.isHidden = false
            spinner.startAnimation(nil)
            iconView.isHidden = true
            textLabel.stringValue = text + L("（仍有任务处理中…）", " (more running…)")
            textLabel.textColor = .labelColor
            presentPanel()
            return
        }
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        iconView.isHidden = false
        let symbol = isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        iconView.contentTintColor = isError ? .systemOrange : .systemGreen
        textLabel.stringValue = text
        textLabel.textColor = .labelColor
        presentPanel()

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.activeTaskCount == 0 else { return }
            self.panel?.orderOut(nil)
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8, execute: work)
    }

    private func ensurePanel() {
        guard panel == nil else { return }
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 42),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let root = NSView()
        root.wantsLayer = true
        p.contentView = root

        let glass = GlassSurfaceView()
        glass.translatesAutoresizingMaskIntoConstraints = false
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 11
        glass.layer?.masksToBounds = true
        glass.layer?.borderWidth = 0.75
        glass.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        root.addSubview(glass)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.widthAnchor.constraint(equalToConstant: 15).isActive = true
        spinner.heightAnchor.constraint(equalToConstant: 15).isActive = true

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 16).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 16).isActive = true

        textLabel.font = .systemFont(ofSize: 12, weight: .medium)
        textLabel.lineBreakMode = .byTruncatingTail

        let row = NSStackView(views: [spinner, iconView, textLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(row)

        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: root.topAnchor),
            glass.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            row.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
            row.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14)
        ])

        self.panel = p
    }

    private func presentPanel() {
        guard let p = panel else { return }
        p.contentView?.layoutSubtreeIfNeeded()
        let fitted = p.contentView?.fittingSize ?? NSSize(width: 280, height: 40)
        let width = min(460, max(210, ceil(fitted.width)))
        let height: CGFloat = 40

        let screen = NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = visible.midX - width * 0.5
        let y = visible.minY + 48
        p.setFrame(NSRect(x: round(x), y: round(y), width: width, height: height), display: true)
        p.orderFrontRegardless()
    }
}
