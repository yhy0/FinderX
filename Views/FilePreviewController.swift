import AppKit
import QuickLookUI

struct PreviewSelection: Equatable {
    let urls: [URL]

    init(_ urls: [URL]) { self.urls = urls.map(\.standardizedFileURL) }

    var codeLanguage: CodeLanguage? {
        guard urls.count == 1, let file = urls.first else { return nil }
        return CodeLanguage(filename: file.lastPathComponent)
    }

    var renderedDocument: (file: URL, format: RenderedPreviewFormat)? {
        guard urls.count == 1, let file = urls.first, let format = RenderedPreviewFormat(file: file)
        else { return nil }
        return (file, format)
    }

    var archiveFile: URL? {
        guard urls.count == 1, let file = urls.first,
              LibArchiveEngine.isSupportedArchiveExtension(for: file)
        else { return nil }
        return file
    }

    func shouldClose(previous: Self, isVisible: Bool) -> Bool {
        isVisible && self == previous
    }
}

/// A partly hidden or missing icon is not a usable Quick Look zoom target.
enum QuickLookSourceAnchor {
    static func visibleIconFrame(_ icon: NSRect, in viewport: NSRect) -> NSRect? {
        guard icon.width > 0, icon.height > 0, viewport.contains(icon) else { return nil }
        return icon
    }
}

@MainActor
final class FilePreviewController: NSObject, @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    static let shared = FilePreviewController()

    private var selection = PreviewSelection([])
    private var generation = 0
    private weak var sourceWindow: NSWindow?
    private var codePanel: CodePreviewPanel?
    private var activeSourceFile: (url: URL, language: CodeLanguage)?
    private var loadedSourceDocument: CodeDocument?
    private var isLoadingMoreSource = false
    private var sourceNeedsReload = false
    private var sourceLoadControl: FileOperationCancellation?
    private var sourceHighlightControl: FileOperationCancellation?
    private var onStepPreview: ((Int) -> [URL]?)?
    private var allowHorizontalStep = false
    private var sourceFrameProvider: ((URL) -> NSRect?)?
    private var activeOnExtractAll: ((URL, String?) -> Void)?
    private var activeOnExtractSelected: ((URL, Set<String>, String?) -> Void)?

    private func ensureCodePanel() -> CodePreviewPanel {
        if let codePanel { return codePanel }
        let created = CodePreviewPanel()
        created.onDismiss = { [weak self] in self?.resetSourceStreamingState() }
        codePanel = created
        return created
    }

    func isPreviewWindow(_ window: NSWindow?, openedFrom source: NSWindow) -> Bool {
        guard sourceWindow === source, let window else { return false }
        if let codePanel, window === codePanel { return true }
        if window === ArchivePreviewPanel.shared { return true }
        return (window as? QLPreviewPanel)?.dataSource === self
    }

    func hasVisibleEntryPreview(ownedBy window: NSWindow) -> Bool {
        guard sourceWindow === window else { return false }
        if codePanel?.isVisible == true { return true }
        if QLPreviewPanel.sharedPreviewPanelExists(),
           let native = QLPreviewPanel.shared(),
           native.isVisible,
           native.dataSource === self {
            return true
        }
        return false
    }

    func closeEntryPreviewIfOwned(by window: NSWindow) {
        guard sourceWindow === window else { return }
        generation += 1
        resetSourceStreamingState()
        codePanel?.orderOut(nil)
        codePanel = nil
        CodeHighlighter.shared.releaseIdleContext()
        if QLPreviewPanel.sharedPreviewPanelExists(),
           let native = QLPreviewPanel.shared(),
           native.isVisible,
           native.dataSource === self {
            native.orderOut(nil)
        }
        selection = PreviewSelection([])
        sourceWindow = nil
        onStepPreview = nil
        sourceFrameProvider = nil
        activeOnExtractAll = nil
        activeOnExtractSelected = nil
    }

    private func resetSourceStreamingState() {
        sourceLoadControl?.cancel()
        sourceLoadControl = nil
        sourceHighlightControl?.cancel()
        sourceHighlightControl = nil
        activeSourceFile = nil
        loadedSourceDocument = nil
        sourceNeedsReload = false
        isLoadingMoreSource = false
    }

    func toggle(
        _ urls: [URL],
        relativeTo window: NSWindow?,
        sourceFrameProvider: (() -> NSRect?)? = nil,
        sourceFrameForItem: ((URL) -> NSRect?)? = nil,
        onExtractAll: ((URL, String?) -> Void)? = nil,
        onExtractSelected: ((URL, Set<String>, String?) -> Void)? = nil,
        onStepPreview: ((Int) -> [URL]?)? = nil,
        allowHorizontalStep: Bool = false
    ) {
        let next = PreviewSelection(urls)
        guard !next.urls.isEmpty else { return }

        let fromArchivePanel = (window === ArchivePreviewPanel.shared)
        let native = QLPreviewPanel.sharedPreviewPanelExists() ? QLPreviewPanel.shared() : nil
        let nativeVisible = native?.isVisible == true && native?.dataSource === self
        let codeVisible = codePanel?.isVisible == true
        let archiveVisible = ArchivePreviewPanel.shared.isVisible
        let anyRelevantVisible = fromArchivePanel
            ? (codeVisible || nativeVisible)
            : (codeVisible || nativeVisible || archiveVisible)
        let shouldClose = next.shouldClose(previous: selection, isVisible: anyRelevantVisible)
        generation += 1
        resetSourceStreamingState()

        if shouldClose {
            codePanel?.orderOut(nil)
            codePanel = nil
            CodeHighlighter.shared.releaseIdleContext()
            if nativeVisible { native?.orderOut(nil) }
            if archiveVisible && !fromArchivePanel { ArchivePreviewPanel.shared.orderOut(nil) }
            self.onStepPreview = nil
            // Quick Look may ask for its destination during dismissal. Keep the
            // weak pane provider until the next preview or source teardown.
            self.activeOnExtractAll = nil
            self.activeOnExtractSelected = nil
            return
        }

        self.onStepPreview = onStepPreview
        self.allowHorizontalStep = allowHorizontalStep
        self.sourceFrameProvider = sourceFrameForItem ?? sourceFrameProvider.map { provider in { _ in provider() } }
        self.activeOnExtractAll = onExtractAll
        self.activeOnExtractSelected = onExtractSelected
        presentSelection(next, relativeTo: window)
    }

    private func presentSelection(_ next: PreviewSelection, relativeTo window: NSWindow?) {
        let fromArchivePanel = (window === ArchivePreviewPanel.shared)
        let native = QLPreviewPanel.sharedPreviewPanelExists() ? QLPreviewPanel.shared() : nil
        let nativeVisible = native?.isVisible == true && native?.dataSource === self
        let archiveVisible = ArchivePreviewPanel.shared.isVisible

        selection = next
        sourceWindow = window
        if let archive = next.archiveFile, LibArchiveEngine.canRead(archive) {
            codePanel?.orderOut(nil)
            codePanel = nil
            CodeHighlighter.shared.releaseIdleContext()
            if nativeVisible { native?.orderOut(nil) }
            ArchivePreviewPanel.shared.present(
                archiveURL: archive,
                relativeTo: window,
                onExtractAll: activeOnExtractAll,
                onExtractSelected: activeOnExtractSelected
            )
        } else if let (file, format) = next.renderedDocument {
            if nativeVisible { native?.orderOut(nil) }
            if archiveVisible && !fromArchivePanel { ArchivePreviewPanel.shared.orderOut(nil) }
            let panel = ensureCodePanel()
            panel.onLoadMoreSource = { [weak self] in
                self?.loadMoreSource()
            }
            panel.allowHorizontalStep = allowHorizontalStep
            panel.onStepPreview = onStepPreview == nil ? nil : { [weak self] delta in
                _ = self?.stepPreview(delta: delta)
            }
            panel.showRenderedPreview(file, format: format) { [weak self] in
                self?.loadSource(from: file, language: format.sourceLanguage, usesSystemFallback: false)
            }
            presentCodePanel(for: file, relativeTo: window)
        } else if let file = next.urls.first, let language = next.codeLanguage {
            if nativeVisible { native?.orderOut(nil) }
            if archiveVisible && !fromArchivePanel { ArchivePreviewPanel.shared.orderOut(nil) }
            let panel = ensureCodePanel()
            panel.onLoadMoreSource = { [weak self] in
                self?.loadMoreSource()
            }
            panel.allowHorizontalStep = allowHorizontalStep
            panel.onStepPreview = onStepPreview == nil ? nil : { [weak self] delta in
                _ = self?.stepPreview(delta: delta)
            }
            panel.showLoading(language: language)
            presentCodePanel(for: file, relativeTo: window)
            loadSource(from: file, language: language, usesSystemFallback: true)
        } else {
            if archiveVisible && !fromArchivePanel { ArchivePreviewPanel.shared.orderOut(nil) }
            showSystemPreview()
        }
    }

    @discardableResult
    private func stepPreview(delta: Int) -> Bool {
        guard let stepper = onStepPreview else { return false }
        guard let nextURLs = stepper(delta), !nextURLs.isEmpty else { return true }
        let next = PreviewSelection(nextURLs)
        guard next != selection else { return true }
        generation += 1
        resetSourceStreamingState()
        presentSelection(next, relativeTo: sourceWindow)
        return true
    }

    private func presentCodePanel(for file: URL, relativeTo window: NSWindow?) {
        let panel = ensureCodePanel()
        panel.title = file.lastPathComponent
        if !panel.isVisible {
            if let window {
                let x = window.frame.midX - panel.frame.width / 2
                let y = window.frame.midY - panel.frame.height / 2
                panel.setFrameOrigin(NSPoint(x: x, y: y))
            } else {
                panel.center()
            }
        }
        panel.makeKeyAndOrderFront(nil)
    }

    private func loadSource(from file: URL, language: CodeLanguage, usesSystemFallback: Bool) {
        let request = generation
        sourceLoadControl?.cancel()
        let control = FileOperationCancellation()
        sourceLoadControl = control
        sourceHighlightControl?.cancel()
        let highlightControl = FileOperationCancellation()
        sourceHighlightControl = highlightControl
        activeSourceFile = (file, language)
        codePanel?.showSourceReading(language: language)
        loadedSourceDocument = nil
        sourceNeedsReload = false
        isLoadingMoreSource = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard !control.isCancelled else { return }
            let document: CodeDocument?
            let sourceChanged: Bool
            do { document = try CodeDocument.read(file, language: language); sourceChanged = false }
            catch { document = nil; sourceChanged = (error as? CodeSourceReadError) == .sourceChanged }
            guard !control.isCancelled else { return }
            let versionChanged = document?.sourceVersion.map { CodeSourceVersion.read(file) != $0 } ?? false
            guard !control.isCancelled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, !control.isCancelled, self.sourceLoadControl === control,
                      self.generation == request, let panel = self.codePanel, panel.isVisible else { return }
                self.sourceLoadControl = nil
                if sourceChanged || versionChanged {
                    self.sourceNeedsReload = true
                    panel.showSourceReloadRequired()
                } else if let document {
                    self.loadedSourceDocument = document
                    panel.render(document, tokens: [])
                    self.scheduleSourceHighlight(document, file: file, textOffset: 0,
                                                 request: request, control: highlightControl)
                } else if usesSystemFallback {
                    self.showSystemPreview()
                } else {
                    self.sourceNeedsReload = true
                    panel.showUnavailableSource()
                }
            }
        }
    }

    private func loadMoreSource() {
        guard !isLoadingMoreSource, let target = activeSourceFile else { return }
        if sourceNeedsReload {
            loadSource(from: target.url, language: target.language, usesSystemFallback: false)
            return
        }
        guard let current = loadedSourceDocument,
              current.isTruncated, let highlightControl = sourceHighlightControl else { return }
        let remaining = CodeDocument.maximumSourcePreviewBytes - Int(current.loadedBytes)
        guard remaining > 0 else { codePanel?.showSourcePreviewLimit(); return }
        let maxBytes = min(remaining, CodeDocument.defaultChunkBytes)
        let request = generation
        let offset = UInt64(current.loadedBytes)
        let control = FileOperationCancellation()
        sourceLoadControl?.cancel()
        sourceLoadControl = control
        isLoadingMoreSource = true
        codePanel?.setLoadMoreBusy(true)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard !control.isCancelled else { return }
            let continuation: (chunk: CodeDocument, merged: CodeDocument)?
            do {
                if let version = current.sourceVersion,
                   let chunk = try CodeDocument.read(target.url, language: target.language, maxBytes: maxBytes,
                                                     offset: offset, expectedVersion: version) {
                    continuation = (chunk, try current.appending(chunk))
                } else { continuation = nil }
            } catch { continuation = nil }
            let chunk = continuation?.chunk
            guard !control.isCancelled else { return }
            let versionCurrent = chunk?.sourceVersion.map { CodeSourceVersion.read(target.url) == $0 } ?? false
            guard !control.isCancelled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, !control.isCancelled, self.sourceLoadControl === control,
                      self.generation == request, let panel = self.codePanel, panel.isVisible else { return }
                self.sourceLoadControl = nil
                self.isLoadingMoreSource = false
                panel.setLoadMoreBusy(false)
                guard let continuation, versionCurrent else {
                    self.sourceHighlightControl?.cancel()
                    self.loadedSourceDocument = nil
                    self.sourceNeedsReload = true
                    panel.showSourceReloadRequired()
                    return
                }
                let merged = continuation.merged
                self.loadedSourceDocument = merged
                panel.append(continuation.chunk, mergedDocument: merged, tokens: [])
                self.scheduleSourceHighlight(continuation.chunk, file: target.url,
                                             textOffset: current.text.utf16.count,
                                             request: request, control: highlightControl)
                if merged.isTruncated && merged.loadedBytes >= Int64(CodeDocument.maximumSourcePreviewBytes) {
                    panel.showSourcePreviewLimit()
                }
            }
        }
    }

    // Text is available immediately; expensive tokenization never gates the first
    // paint or a validated continuation. Each batch belongs to one source generation.
    private func scheduleSourceHighlight(_ document: CodeDocument, file: URL, textOffset: Int,
                                         request: Int, control: FileOperationCancellation) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard !control.isCancelled else { return }
            let tokens = CodeHighlighter.shared.tokens(for: document, isCancelled: { control.isCancelled })
            guard !control.isCancelled else { return }
            let changed = document.sourceVersion.map { CodeSourceVersion.read(file) != $0 } ?? false
            let length = document.text.utf16.count
            DispatchQueue.main.async { [weak self] in
                guard let self, let panel = self.codePanel,
                      self.canApplySourceHighlight(document, request: request, control: control) else { return }
                if changed {
                    control.cancel()
                    self.sourceLoadControl?.cancel()
                    self.sourceLoadControl = nil
                    self.isLoadingMoreSource = false
                    self.loadedSourceDocument = nil
                    self.sourceNeedsReload = true
                    panel.showSourceReloadRequired()
                    return
                }
                panel.applySourceHighlight(tokens, textOffset: textOffset, chunkLength: length) { [weak self] in
                    self?.canApplySourceHighlight(document, request: request, control: control) == true
                }
            }
        }
    }

    private func canApplySourceHighlight(_ document: CodeDocument, request: Int,
                                         control: FileOperationCancellation) -> Bool {
        !control.isCancelled && sourceHighlightControl === control && generation == request &&
            !sourceNeedsReload && codePanel?.isVisible == true &&
            loadedSourceDocument?.sourceVersion == document.sourceVersion && loadedSourceDocument != nil
    }

    private func showSystemPreview() {
        resetSourceStreamingState()
        codePanel?.orderOut(nil)
        codePanel = nil
        CodeHighlighter.shared.releaseIdleContext()
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { selection.urls.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard selection.urls.indices.contains(index) else { return nil }
        return selection.urls[index] as NSURL
    }

    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        guard let url = item?.previewItemURL else { return .zero }
        return sourceFrameProvider?(url.standardizedFileURL) ?? .zero
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown,
              event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty else {
            return false
        }
        if event.keyCode == 126 || (allowHorizontalStep && event.keyCode == 123) {
            return stepPreview(delta: -1)
        }
        if event.keyCode == 125 || (allowHorizontalStep && event.keyCode == 124) {
            return stepPreview(delta: 1)
        }
        return false
    }
}

final class CodePreviewPanel: NSPanel {
    private let summary = NSTextField(labelWithString: "")
    private let tabs = NSSegmentedControl(labels: [L("网页", "Page"), L("源码", "Source")],
                                          trackingMode: .selectOne, target: nil, action: nil)
    private let loadMoreButton = NSButton(title: L("加载更多", "Load More"), target: nil, action: nil)
    private let browserButton = NSButton(title: L("在浏览器打开", "Open in Browser"), target: nil, action: nil)
    private let scroll = GlassScrollView.makeScrollableTextView()
    private var textView: NSTextView { scroll.documentView as! NSTextView }
    private var webPage: HTMLPreviewView?
    private var htmlFile: URL?
    private var renderedFormat: RenderedPreviewFormat?
    private var loadRenderedSource: (() -> Void)?
    private var renderedSummaryText: String = ""
    private var renderedIsTruncated: Bool = false
    private var sourceSummaryText: String = ""
    private var sourceIsTruncated: Bool = false
    private var sourceReloadRequired = false

    var onLoadMoreSource: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onStepPreview: ((Int) -> Void)?
    var allowHorizontalStep = false

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 770, height: 550),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered, defer: false
        )
        isReleasedWhenClosed = false
        minSize = NSSize(width: 330, height: 220)

        let content = NSView()
        contentView = content

        summary.font = .systemFont(ofSize: 12, weight: .medium)
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingMiddle
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        tabs.isHidden = true
        tabs.target = self
        tabs.action = #selector(changeRenderedView)
        tabs.setAccessibilityLabel(L("预览模式", "Preview Mode"))
        tabs.setContentHuggingPriority(.required, for: .horizontal)

        loadMoreButton.isHidden = true
        loadMoreButton.target = self
        loadMoreButton.action = #selector(loadMoreClicked)
        loadMoreButton.bezelStyle = .inline
        loadMoreButton.setContentHuggingPriority(.required, for: .horizontal)

        browserButton.isHidden = true
        browserButton.target = self
        browserButton.action = #selector(openInBrowser)
        browserButton.bezelStyle = .inline
        browserButton.setContentHuggingPriority(.required, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let header = NSStackView(views: [tabs, summary, spacer, loadMoreButton, browserButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 10

        let divider = SoftSeparatorView(axis: .horizontal)
        CodePreviewText.configure(textView)
        textView.setAccessibilityLabel(L("源码预览", "Source Code Preview"))
        scroll.autohidesScrollers = true

        for view in [header, divider, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            divider.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            divider.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
        initialFirstResponder = textView
    }

    func showLoading(language: CodeLanguage) {
        discardRenderedPreview()
        showSourceReading(language: language)
    }

    func showSourceReading(language: CodeLanguage) {
        sourceReloadRequired = false
        sourceSummaryText = L("正在读取 \(language.title)…", "Reading \(language.title)…")
        sourceIsTruncated = false
        setLoadMoreBusy(false)
        syncHeaderState()
        textView.string = ""
    }

    func showRenderedPreview(_ file: URL, format: RenderedPreviewFormat, loadSource: @escaping () -> Void) {
        discardRenderedPreview()
        guard let contentView else { return }
        renderedFormat = format
        htmlFile = format == .html ? file : nil
        loadRenderedSource = loadSource
        renderedSummaryText = format.displayTitle
        renderedIsTruncated = false
        sourceSummaryText = L("正在读取源码…", "Reading source…")
        sourceIsTruncated = false

        tabs.isHidden = false
        browserButton.isHidden = format != .html
        tabs.setLabel(format == .html ? L("网页", "Page") : L("预览", "Preview"), forSegment: 0)
        tabs.selectedSegment = 0
        scroll.isHidden = true
        textView.string = L("正在读取源码…", "Reading source…")
        syncHeaderState()

        let page = HTMLPreviewView(
            file: file, format: format,
            loadingText: L("正在加载预览…", "Loading preview…"),
            failureText: L("无法预览此文档。", "This document couldn’t be previewed."),
            onStreamStateChanged: { [weak self] doc, recordCount, budgetReached in
                guard let self else { return }
                self.renderedIsTruncated = doc.isTruncated && !budgetReached
                if let recordCount {
                    self.renderedSummaryText = doc.isTruncated
                        ? L("\(format.displayTitle) · \(recordCount) 条 · \(doc.formattedByteProgress)",
                            "\(format.displayTitle) · \(recordCount) records · \(doc.formattedByteProgress)")
                        : L("\(format.displayTitle) · \(recordCount) 条",
                            "\(format.displayTitle) · \(recordCount) records")
                } else {
                    self.renderedSummaryText = doc.isTruncated
                        ? "\(format.displayTitle) · \(doc.formattedByteProgress)"
                        : format.displayTitle
                }
                if budgetReached && doc.isTruncated {
                    self.renderedSummaryText += L(" · 已达预览上限", " · Preview limit reached")
                }
                self.setLoadMoreBusy(false)
                self.syncHeaderState()
            }
        )
        page.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(page)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: scroll.topAnchor),
            page.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            page.bottomAnchor.constraint(equalTo: scroll.bottomAnchor)
        ])
        webPage = page
        makeFirstResponder(tabs)
    }

    func render(_ document: CodeDocument, tokens: [CodeToken]) {
        sourceReloadRequired = false
        sourceSummaryText = sourceSummary(for: document)
        sourceIsTruncated = document.isTruncated
        syncHeaderState()
        CodePreviewText.render(document, tokens: tokens, in: textView)
    }

    func append(_ chunk: CodeDocument, mergedDocument: CodeDocument, tokens: [CodeToken]) {
        sourceSummaryText = sourceSummary(for: mergedDocument)
        sourceIsTruncated = mergedDocument.isTruncated
        syncHeaderState()
        CodePreviewText.append(chunk, tokens: tokens, in: textView)
    }

    func applySourceHighlight(_ tokens: [CodeToken], textOffset: Int, chunkLength: Int,
                              isCurrent: @escaping () -> Bool) {
        guard !tokens.isEmpty else { return }
        func step(_ start: Int) {
            guard isCurrent(), start < tokens.count else { return }
            let end = min(start + 512, tokens.count)
            CodePreviewText.applyHighlightBatch(tokens[start..<end], offset: textOffset,
                                                chunkLength: chunkLength, in: textView)
            if end < tokens.count {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.008) { step(end) }
            }
        }
        step(0)
    }

    func setLoadMoreBusy(_ busy: Bool) {
        loadMoreButton.isEnabled = !busy
        if busy { loadMoreButton.title = L("加载中…", "Loading…") }
        else { syncLoadMoreTitle() }
    }

    func showSourcePreviewLimit() {
        sourceSummaryText += L(" · 已达预览上限", " · Preview limit reached")
        sourceIsTruncated = false
        syncHeaderState()
    }

    func showSourceReloadRequired() {
        sourceReloadRequired = true
        sourceSummaryText = L("源码已变化或读取失败", "Source changed or unreadable")
        sourceIsTruncated = false
        textView.string = L("已停止读取以避免拼接不同版本。请重新读取源码。", "Reading stopped to avoid mixing file versions. Reload the source to continue.")
        setLoadMoreBusy(false)
        syncHeaderState()
    }

    func showUnavailableSource() {
        sourceReloadRequired = true
        sourceSummaryText = L("无法读取源码", "Source Unavailable")
        sourceIsTruncated = false
        syncHeaderState()
        textView.string = L("源码无法读取（可能是二进制文件或非 UTF-8 编码）。",
                            "The source could not be read (it may be binary or non-UTF-8).")
    }

    private func sourceSummary(for document: CodeDocument) -> String {
        document.isTruncated
            ? "\(document.language.title) · \(document.formattedByteProgress)"
            : document.language.title
    }

    private func syncHeaderState() {
        syncLoadMoreTitle()
        let showingRendered = webPage != nil && tabs.selectedSegment == 0
        if showingRendered {
            summary.stringValue = renderedSummaryText
            loadMoreButton.isHidden = !renderedIsTruncated
        } else {
            summary.stringValue = sourceSummaryText
            loadMoreButton.isHidden = !sourceIsTruncated && !sourceReloadRequired
        }
    }

    private func syncLoadMoreTitle() {
        guard loadMoreButton.isEnabled else { return }
        let showingRendered = webPage != nil && tabs.selectedSegment == 0
        loadMoreButton.title = !showingRendered && sourceReloadRequired ? L("重新读取", "Reload Source") : L("加载更多", "Load More")
    }

    @objc private func changeRenderedView() {
        let showingSource = tabs.selectedSegment == 1
        webPage?.isHidden = showingSource
        scroll.isHidden = !showingSource
        syncHeaderState()
        if showingSource {
            let load = loadRenderedSource
            loadRenderedSource = nil
            load?()
        }
    }

    @objc private func loadMoreClicked() {
        let showingRendered = webPage != nil && tabs.selectedSegment == 0
        if showingRendered {
            setLoadMoreBusy(true)
            webPage?.loadMore()
        } else {
            onLoadMoreSource?()
        }
    }

    @objc private func openInBrowser() {
        guard let htmlFile else { return }
        let workspace = NSWorkspace.shared
        let browser = workspace.urlForApplication(toOpen: URL(string: "https://localhost/")!)
        if let browser {
            workspace.open([htmlFile], withApplicationAt: browser,
                           configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        } else {
            workspace.open(htmlFile)
        }
    }

    private func discardRenderedPreview() {
        webPage?.stop()
        webPage?.removeFromSuperview()
        webPage = nil
        htmlFile = nil
        renderedFormat = nil
        loadRenderedSource = nil
        renderedSummaryText = ""
        renderedIsTruncated = false
        sourceSummaryText = ""
        sourceIsTruncated = false
        sourceReloadRequired = false
        tabs.isHidden = true
        browserButton.isHidden = true
        loadMoreButton.isHidden = true
        setLoadMoreBusy(false)
        scroll.isHidden = false
        makeFirstResponder(textView)
    }

    override func orderOut(_ sender: Any?) {
        onDismiss?()
        discardRenderedPreview()
        textView.string = ""
        CodeHighlighter.shared.releaseIdleContext()
        super.orderOut(sender)
    }

    override func close() {
        onDismiss?()
        discardRenderedPreview()
        textView.string = ""
        CodeHighlighter.shared.releaseIdleContext()
        super.close()
    }

    private func isSourceScrollAtBoundary(delta: Int) -> Bool {
        guard let docView = scroll.documentView else { return true }
        let visible = scroll.contentView.documentVisibleRect
        let docHeight = docView.bounds.height
        if docHeight <= visible.height + 2.0 {
            return true
        }
        if delta < 0 {
            return visible.minY <= 2.0
        } else {
            return visible.maxY >= docHeight - 2.0
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty {
            if event.keyCode == 49 || event.keyCode == 53 {
                orderOut(nil)
                return
            }
            let isVerticalStep = (event.keyCode == 126 || event.keyCode == 125)
            let isHorizontalStep = allowHorizontalStep && (event.keyCode == 123 || event.keyCode == 124)
            if (isVerticalStep || isHorizontalStep), let step = onStepPreview {
                let delta = (event.keyCode == 126 || event.keyCode == 123) ? -1 : 1
                if isHorizontalStep {
                    step(delta)
                    return
                }
                let showingRendered = webPage != nil && tabs.selectedSegment == 0
                if showingRendered, let page = webPage {
                    page.checkAtScrollBoundary(delta: delta) { [weak page] atBoundary in
                        if atBoundary {
                            step(delta)
                        } else {
                            page?.scrollBy(delta: delta)
                        }
                    }
                    return
                }
                if isSourceScrollAtBoundary(delta: delta) {
                    step(delta)
                    return
                }
            }
        }
        super.sendEvent(event)
    }
}
