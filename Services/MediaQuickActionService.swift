import AppKit
import Darwin
@preconcurrency import AVFoundation
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum MediaImageFormat: String, Sendable {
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

enum MediaQuickAction: Sendable {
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

struct MediaQuickActionResult: Sendable {
    let outputURLs: [URL]
    let inputTotalBytes: Int64
    let outputTotalBytes: Int64
    let failedCount: Int
    let isCompressionAction: Bool

    var summaryText: String {
        if outputURLs.isEmpty {
            return L("未生成输出。请检查格式、权限、文件是否变化或像素／页数／字节安全上限；原文件未修改。", "No output. Check format, permissions, source changes, or pixel/page/byte safety limits; originals were not modified.")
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
            parts.append(L("\(failedCount) 项未完成（格式、权限、文件变化或安全上限）", "\(failedCount) not completed (format, permission, changed file, or safety limit)"))
        }
        return parts.joined(separator: " · ")
    }
}

/// Serialize expensive user requests. Every invocation still gets its own result/HUD completion,
/// but several large image/PDF decoders never compete for the same memory budget.
private actor MediaQuickActionGate {
    private var active = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !active { active = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        if waiters.isEmpty { active = false }
        else { waiters.removeFirst().resume() }
    }
}

enum MediaQuickActionService {
    private static let gate = MediaQuickActionGate()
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
            hud.showCompletion(result.summaryText, isError: result.outputURLs.isEmpty || result.failedCount > 0)
            if !result.outputURLs.isEmpty {
                onComplete?(result.outputURLs)
            }
        }
    }

    private static func execute(action: MediaQuickAction, urls: [URL]) async -> MediaQuickActionResult {
        await gate.acquire()
        let result: MediaQuickActionResult
        switch action {
        case .extractAudioM4A:
            result = await runAVExport(urls: urls, preset: AVAssetExportPresetAppleM4A, fileType: .m4a, suffix: "_audio", ext: "m4a")
        case .compressVideo720p:
            result = await runAVExport(urls: urls, preset: AVAssetExportPreset1280x720, fileType: .mp4, suffix: "_720p", ext: "mp4")
        default:
            let worker = Task.detached(priority: .userInitiated) { executeSync(action: action, urls: urls) }
            result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        }
        await gate.release()
        return result
    }

    /// Pure file workflow entry (no HUD). Used by synthetic-fixture regression tests as well.
    static func executeSync(action: MediaQuickAction, urls: [URL]) -> MediaQuickActionResult {
        let inputBytes = totalFileSize(of: urls)
        var outputs: [URL] = []
        var failed = 0

        switch action {
        case .convertImage(let format):
            for url in urls {
                if !Task.isCancelled, let out = autoreleasepool(invoking: { convertImage(url, to: format) }) {
                    outputs.append(out)
                } else {
                    failed += 1
                }
            }

        case .compressImageStandard:
            for url in urls {
                if !Task.isCancelled, let out = autoreleasepool(invoking: { compressImage(url, quality: 0.75, maxPixelDimension: nil, suffix: "_compressed") }) {
                    outputs.append(out)
                } else {
                    failed += 1
                }
            }

        case .compressImageCompact:
            for url in urls {
                if !Task.isCancelled, let out = autoreleasepool(invoking: { compressImage(url, quality: 0.72, maxPixelDimension: 1920, suffix: "_compact") }) {
                    outputs.append(out)
                } else {
                    failed += 1
                }
            }

        case .stripImageMetadata:
            for url in urls {
                if !Task.isCancelled, let out = autoreleasepool(invoking: { stripMetadata(from: url) }) {
                    outputs.append(out)
                } else {
                    failed += 1
                }
            }

        case .imagesToPDF:
            if !Task.isCancelled, let out = autoreleasepool(invoking: { combineImagesToPDF(urls) }) {
                outputs.append(out)
            } else {
                failed += 1
            }

        case .mergePDFs:
            if !Task.isCancelled, let out = autoreleasepool(invoking: { mergePDFs(urls) }) {
                outputs.append(out)
            } else {
                failed += 1
            }

        case .pdfToPNGs:
            for url in urls {
                if !Task.isCancelled, let folder = autoreleasepool(invoking: { exportPDFToPNGs(url) }) {
                    outputs.append(folder)
                } else {
                    failed += 1
                }
            }

        case .compressPDF:
            for url in urls {
                if !Task.isCancelled, let out = autoreleasepool(invoking: { compressPDF(url) }) {
                    outputs.append(out)
                } else {
                    failed += 1
                }
            }

        case .extractAudioM4A, .compressVideo720p:
            break
        }

        let outputBytes = totalFileSize(of: outputs)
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

    private struct ImageInput {
        let source: CGImageSource
        let properties: [CFString: Any]
        let pixelCount: Int64
        let version: MediaInputVersion
    }

    /// Read metadata first with caching disabled. A declared oversized image is never submitted
    /// for full decode; the compact action may process a larger source via ImageIO downsampling.
    private static func imageInput(_ url: URL, downsample: Bool = false) -> ImageInput? {
        guard let version = MediaInputVersion(url), version.size <= MediaResourceBudget.maxInputBytes,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width.isFinite, height.isFinite, width >= 1, height >= 1,
              width <= Double(MediaResourceBudget.maxImageDimension), height <= Double(MediaResourceBudget.maxImageDimension) else { return nil }
        let pixels = Int64(ceil(width)) * Int64(ceil(height))
        let depth = (properties[kCGImagePropertyDepth] as? NSNumber)?.intValue ?? 8
        guard depth > 0, depth <= 16,
              pixels <= (downsample ? MediaResourceBudget.maxThumbnailSourcePixels : MediaResourceBudget.maxImagePixels),
              downsample || pixels <= MediaResourceBudget.maxDecodedImageBytes / (depth > 8 ? 8 : 4) else { return nil }
        return ImageInput(source: source, properties: properties, pixelCount: pixels, version: version)
    }

    private static func validateDecodedImage(_ image: CGImage) -> Bool {
        guard image.width > 0, image.height > 0,
              image.width <= MediaResourceBudget.maxImageDimension, image.height <= MediaResourceBudget.maxImageDimension,
              Int64(image.width) * Int64(image.height) <= MediaResourceBudget.maxImagePixels else { return false }
        let (bytes, overflow) = Int64(image.bytesPerRow).multipliedReportingOverflow(by: Int64(image.height))
        return !overflow && bytes <= MediaResourceBudget.maxDecodedImageBytes
    }

    private static func decodedImage(_ input: ImageInput) -> CGImage? {
        guard let image = CGImageSourceCreateImageAtIndex(input.source, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary), validateDecodedImage(image) else { return nil }
        return image
    }

    private static func imageHasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    private static func flattenOntoWhiteBackground(_ image: CGImage) -> CGImage? {
        guard imageHasAlpha(image) else { return image }
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// All ImageIO writers target the private staged payload. Finalize failure leaves no final
    /// name behind; exclusive publication never replaces even a dangling symbolic link.
    private static func writeImage(_ image: CGImage, format: MediaImageFormat, options: [CFString: Any],
                                   directory: URL, baseName: String, version: MediaInputVersion) -> URL? {
        MediaOutputPublication.file(in: directory, baseName: baseName, ext: format.fileExtension) { temporary in
            guard let dest = CGImageDestinationCreateWithURL(temporary as CFURL, format.utType.identifier as CFString, 1, nil) else { return false }
            CGImageDestinationAddImage(dest, image, options as CFDictionary)
            return CGImageDestinationFinalize(dest) && version.isCurrent
        }
    }

    private static func convertImage(_ sourceURL: URL, to format: MediaImageFormat) -> URL? {
        guard let input = imageInput(sourceURL), let raw = decodedImage(input),
              let image = (format == .jpeg ? flattenOntoWhiteBackground(raw) : raw) else { return nil }
        var options: [CFString: Any] = [:]
        if format == .jpeg { options[kCGImageDestinationLossyCompressionQuality] = 0.85 }
        else if format == .heic { options[kCGImageDestinationLossyCompressionQuality] = 0.82 }
        if let orientation = input.properties[kCGImagePropertyOrientation] { options[kCGImagePropertyOrientation] = orientation }
        return writeImage(image, format: format, options: options, directory: sourceURL.deletingLastPathComponent(),
                          baseName: sourceURL.deletingPathExtension().lastPathComponent, version: input.version)
    }

    private static func compressImage(_ sourceURL: URL, quality: CGFloat, maxPixelDimension: CGFloat?, suffix: String) -> URL? {
        guard let input = imageInput(sourceURL, downsample: maxPixelDimension != nil) else { return nil }
        let cgImage: CGImage?
        if let maxDim = maxPixelDimension {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxDim)
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(input.source, 0, options as CFDictionary)
        } else { cgImage = decodedImage(input) }
        guard let raw = cgImage, validateDecodedImage(raw) else { return nil }
        let ext = sourceURL.pathExtension.lowercased()
        let format: MediaImageFormat
        if ext == "heic" || ext == "heif" { format = .heic }
        else if imageHasAlpha(raw) && maxPixelDimension != nil && (ext == "png" || ext == "webp") { format = .png }
        else { format = .jpeg }
        guard let image = (format == .jpeg ? flattenOntoWhiteBackground(raw) : raw) else { return nil }
        var options: [CFString: Any] = [:]
        if format == .jpeg || format == .heic { options[kCGImageDestinationLossyCompressionQuality] = quality }
        if maxPixelDimension == nil, let orientation = input.properties[kCGImagePropertyOrientation] {
            options[kCGImagePropertyOrientation] = orientation
        }
        return writeImage(image, format: format, options: options, directory: sourceURL.deletingLastPathComponent(),
                          baseName: sourceURL.deletingPathExtension().lastPathComponent + suffix, version: input.version)
    }

    private static func stripMetadata(from sourceURL: URL) -> URL? {
        guard let input = imageInput(sourceURL), let image = decodedImage(input) else { return nil }
        let format: MediaImageFormat
        switch sourceURL.pathExtension.lowercased() {
        case "png": format = .png
        case "heic", "heif": format = .heic
        case "tiff", "tif": format = .tiff
        default: format = .jpeg
        }
        // Preserve the established EXIF/GPS stripping semantics: pixels, orientation and
        // compression quality only. Never copy the original metadata dictionary.
        var options: [CFString: Any] = [:]
        if format == .jpeg || format == .heic { options[kCGImageDestinationLossyCompressionQuality] = 0.90 }
        if let orientation = input.properties[kCGImagePropertyOrientation] { options[kCGImagePropertyOrientation] = orientation }
        return writeImage(image, format: format, options: options, directory: sourceURL.deletingLastPathComponent(),
                          baseName: sourceURL.deletingPathExtension().lastPathComponent + "_clean", version: input.version)
    }

    // MARK: - PDFKit Operations

    private struct PDFInput {
        let doc: PDFDocument
        let version: MediaInputVersion
    }

    private static func pdfInput(_ url: URL) -> PDFInput? {
        guard let version = MediaInputVersion(url), version.size <= MediaResourceBudget.maxInputBytes,
              let document = PDFDocument(url: url), !document.isLocked,
              document.pageCount > 0, document.pageCount <= MediaResourceBudget.maxPDFPages else { return nil }
        return PDFInput(doc: document, version: version)
    }

    private static func writePDF(_ doc: PDFDocument, directory: URL, baseName: String,
                                 versions: [MediaInputVersion]) -> URL? {
        MediaOutputPublication.file(in: directory, baseName: baseName, ext: "pdf") { temporary in
            !Task.isCancelled && doc.write(to: temporary) && versions.allSatisfy(\.isCurrent)
        }
    }

    private static func combineImagesToPDF(_ urls: [URL]) -> URL? {
        guard let first = urls.first, urls.count <= MediaResourceBudget.maxRasterPDFPages else { return nil }
        let pdf = PDFDocument()
        var retainedPixels: Int64 = 0
        var inputBytes: Int64 = 0
        var versions: [MediaInputVersion] = []
        for url in urls {
            guard !Task.isCancelled, let input = imageInput(url),
                  MediaResourceBudget.accumulating(input.pixelCount, into: &retainedPixels, limit: MediaResourceBudget.maxRetainedRasterPixels),
                  MediaResourceBudget.accumulating(input.version.size, into: &inputBytes, limit: MediaResourceBudget.maxInputBytes) else { return nil }
            let page: PDFPage? = autoreleasepool {
                // Decode a single first frame with the source orientation, not all GIF/TIFF
                // representations retained by NSImage(contentsOf:). Keep its physical DPI size.
                let width = (input.properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 1
                let height = (input.properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 1
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(width, height)
                ]
                guard let cg = CGImageSourceCreateThumbnailAtIndex(input.source, 0, options as CFDictionary), validateDecodedImage(cg) else { return nil }
                let dx = (input.properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
                let dy = (input.properties[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue ?? 72
                let dpiX = dx.isFinite && dx >= 12 && dx <= 1_200 ? dx : 72
                let dpiY = dy.isFinite && dy >= 12 && dy <= 1_200 ? dy : 72
                let rotated = [5, 6, 7, 8].contains((input.properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1)
                let size = NSSize(width: Double(cg.width) * 72 / (rotated ? dpiY : dpiX),
                                  height: Double(cg.height) * 72 / (rotated ? dpiX : dpiY))
                return PDFPage(image: NSImage(cgImage: cg, size: size))
            }
            guard let page else { return nil }
            pdf.insert(page, at: pdf.pageCount)
            versions.append(input.version)
        }
        let baseName = urls.count == 1 ? first.deletingPathExtension().lastPathComponent
            : "\(first.deletingPathExtension().lastPathComponent)_combined"
        return writePDF(pdf, directory: first.deletingLastPathComponent(), baseName: baseName, versions: versions)
    }

    private static func mergePDFs(_ urls: [URL]) -> URL? {
        guard let first = urls.first, urls.count >= 2, urls.count <= MediaResourceBudget.maxPDFPages else { return nil }
        let merged = PDFDocument()
        var bytes: Int64 = 0
        var versions: [MediaInputVersion] = []
        for url in urls {
            guard !Task.isCancelled, let input = pdfInput(url),
                  input.doc.pageCount <= MediaResourceBudget.maxPDFPages - merged.pageCount,
                  MediaResourceBudget.accumulating(input.version.size, into: &bytes, limit: MediaResourceBudget.maxInputBytes) else { return nil }
            for index in 0..<input.doc.pageCount {
                guard !Task.isCancelled, let page = input.doc.page(at: index) else { return nil }
                merged.insert(page, at: merged.pageCount)
            }
            versions.append(input.version)
        }
        return writePDF(merged, directory: first.deletingLastPathComponent(),
                        baseName: first.deletingPathExtension().lastPathComponent + "_merged", versions: versions)
    }

    private struct PageRasterPlan {
        let box: CGRect
        let size: MediaResourceBudget.RasterSize
    }

    /// Preflight the entire document before drawing any page. A bad later page cannot result
    /// in an apparently successful but incomplete PDF or PNG directory.
    private static func rasterPlan(_ doc: PDFDocument, scale: CGFloat, totalLimit: Int64) -> [PageRasterPlan]? {
        guard doc.pageCount <= MediaResourceBudget.maxRasterPDFPages else { return nil }
        var plan: [PageRasterPlan] = []
        var total: Int64 = 0
        for index in 0..<doc.pageCount {
            guard !Task.isCancelled, let page = doc.page(at: index) else { return nil }
            let box = page.bounds(for: .mediaBox)
            guard box.origin.x.isFinite, box.origin.y.isFinite,
                  let size = MediaResourceBudget.rasterSize(width: box.width, height: box.height, scale: scale),
                  MediaResourceBudget.accumulating(size.pixels, into: &total, limit: totalLimit) else { return nil }
            plan.append(PageRasterPlan(box: box, size: size))
        }
        return plan
    }

    private static func renderPage(_ page: PDFPage, plan: PageRasterPlan, scale: CGFloat, alpha: CGImageAlphaInfo) -> CGImage? {
        let w = plan.size.width, h = plan.size.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: alpha.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -plan.box.origin.x, y: -plan.box.origin.y)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }

    private static func exportPDFToPNGs(_ pdfURL: URL) -> URL? {
        let scale: CGFloat = 2.0
        guard let input = pdfInput(pdfURL), let plans = rasterPlan(input.doc, scale: scale, totalLimit: MediaResourceBudget.maxTotalRasterPixels),
              let stage = try? MediaOutputPublication(directory: pdfURL.deletingLastPathComponent()) else { return nil }
        defer { stage.cleanup() }
        let outDir = stage.payload(ext: nil)
        do { try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: false) }
        catch { return nil }
        var outputBytes: Int64 = 0
        for (index, plan) in plans.enumerated() {
            guard !Task.isCancelled else { return nil }
            let success = autoreleasepool { () -> Bool in
                guard let page = input.doc.page(at: index),
                      let image = renderPage(page, plan: plan, scale: scale, alpha: .premultipliedLast) else { return false }
                let pageFile = outDir.appendingPathComponent(String(format: "page_%03d.png", index + 1))
                guard let dest = CGImageDestinationCreateWithURL(pageFile as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
                CGImageDestinationAddImage(dest, image, nil)
                guard CGImageDestinationFinalize(dest), let status = try? fileStatus(at: pageFile), status.st_size > 0 else { return false }
                return MediaResourceBudget.accumulating(Int64(status.st_size), into: &outputBytes, limit: MediaResourceBudget.maxOutputBytes)
            }
            guard success else { return nil }
        }
        guard input.version.isCurrent else { return nil }
        return try? stage.publishDirectory(outDir, baseName: pdfURL.deletingPathExtension().lastPathComponent + "_pages", expectedFiles: plans.count)
    }

    private static func compressPDF(_ pdfURL: URL) -> URL? {
        let scale: CGFloat = 150.0 / 72.0
        guard let input = pdfInput(pdfURL),
              let plans = rasterPlan(input.doc, scale: scale, totalLimit: MediaResourceBudget.maxRetainedRasterPixels) else { return nil }
        let output = PDFDocument()
        var bytes: Int64 = 0
        for (index, plan) in plans.enumerated() {
            guard !Task.isCancelled else { return nil }
            let outputPage: PDFPage? = autoreleasepool {
                guard let page = input.doc.page(at: index),
                      let cg = renderPage(page, plan: plan, scale: scale, alpha: .noneSkipLast) else { return nil }
                let jpeg = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(jpeg as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
                CGImageDestinationAddImage(destination, cg, [kCGImageDestinationLossyCompressionQuality: 0.65] as CFDictionary)
                guard CGImageDestinationFinalize(destination),
                      MediaResourceBudget.accumulating(Int64(jpeg.length), into: &bytes, limit: MediaResourceBudget.maxOutputBytes),
                      let image = NSImage(data: jpeg as Data) else { return nil }
                return PDFPage(image: image)
            }
            guard let outputPage else { return nil }
            output.insert(outputPage, at: output.pageCount)
        }
        return writePDF(output, directory: pdfURL.deletingLastPathComponent(),
                        baseName: pdfURL.deletingPathExtension().lastPathComponent + "_compressed", versions: [input.version])
    }

    // MARK: - AVFoundation Operations

    private static func runAVExport(
        urls: [URL],
        preset: String,
        fileType: AVFileType,
        suffix: String,
        ext: String
    ) async -> MediaQuickActionResult {
        let inputBytes = totalFileSize(of: urls)
        var outputs: [URL] = []
        var failed = 0

        for url in urls {
            guard !Task.isCancelled, let version = MediaInputVersion(url),
                  let stage = try? MediaOutputPublication(directory: url.deletingLastPathComponent()) else {
                failed += 1
                continue
            }
            defer { stage.cleanup() }
            let asset = AVURLAsset(url: url)
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
                failed += 1
                continue
            }
            let baseName = url.deletingPathExtension().lastPathComponent + suffix
            let temporary = stage.payload(ext: ext)
            session.outputURL = temporary
            session.outputFileType = fileType
            session.shouldOptimizeForNetworkUse = true

            await withTaskCancellationHandler(operation: {
                await withCheckedContinuation { continuation in
                    session.exportAsynchronously { continuation.resume() }
                    if Task.isCancelled { session.cancelExport() }
                }
            }, onCancel: { session.cancelExport() })
            // Do not impose an AV truncation limit that could produce a misleading shortened
            // success. A full completed export must instead pass our byte budget and identity
            // validation before its exclusive publication; any partial encoder output is private.
            if !Task.isCancelled, session.status == .completed, version.isCurrent,
               let published = try? stage.publishFile(temporary, baseName: baseName, ext: ext,
                                                       maximumBytes: MediaResourceBudget.maxAVOutputBytes) {
                outputs.append(published)
            } else {
                failed += 1
            }
        }

        let outputBytes = totalFileSize(of: outputs)
        return MediaQuickActionResult(
            outputURLs: outputs,
            inputTotalBytes: inputBytes,
            outputTotalBytes: outputBytes,
            failedCount: failed,
            isCompressionAction: (preset == AVAssetExportPreset1280x720)
        )
    }

    // MARK: - Helpers

    private static func totalFileSize(of urls: [URL]) -> Int64 {
        var total: Int64 = 0
        for url in urls {
            // Input symlinks are intentionally followed read-only. Never use the resulting
            // location for an output or removal operation.
            let resolved = url.resolvingSymlinksInPath()
            guard let status = try? fileStatus(at: resolved), status.st_mode & S_IFMT == S_IFREG else { continue }
            if !MediaResourceBudget.accumulating(max(0, Int64(status.st_size)), into: &total, limit: Int64.max) { return Int64.max }
        }
        return total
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

        let pill = FloatingGlassPillView(cornerRadius: 20)
        pill.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(pill)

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
        pill.contentContainer.addSubview(row)

        NSLayoutConstraint.activate([
            pill.topAnchor.constraint(equalTo: root.topAnchor),
            pill.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            pill.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            pill.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            row.topAnchor.constraint(equalTo: pill.contentContainer.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: pill.contentContainer.bottomAnchor, constant: -10),
            row.leadingAnchor.constraint(equalTo: pill.contentContainer.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: pill.contentContainer.trailingAnchor, constant: -14)
        ])

        p.keepActiveGlassAppearance()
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
