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

@MainActor
final class FilePreviewController: NSObject, @preconcurrency QLPreviewPanelDataSource {
    static let shared = FilePreviewController()

    private var selection = PreviewSelection([])
    private var generation = 0
    private weak var sourceWindow: NSWindow?
    private var codePanel: CodePreviewPanel?

    private func ensureCodePanel() -> CodePreviewPanel {
        if let codePanel { return codePanel }
        let created = CodePreviewPanel()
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
    }

    func toggle(
        _ urls: [URL],
        relativeTo window: NSWindow?,
        onExtractAll: ((URL, String?) -> Void)? = nil,
        onExtractSelected: ((URL, Set<String>, String?) -> Void)? = nil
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

        if shouldClose {
            codePanel?.orderOut(nil)
            codePanel = nil
            CodeHighlighter.shared.releaseIdleContext()
            if nativeVisible { native?.orderOut(nil) }
            if archiveVisible && !fromArchivePanel { ArchivePreviewPanel.shared.orderOut(nil) }
            return
        }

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
                onExtractAll: onExtractAll,
                onExtractSelected: onExtractSelected
            )
        } else if let (file, format) = next.renderedDocument {
            if nativeVisible { native?.orderOut(nil) }
            if archiveVisible && !fromArchivePanel { ArchivePreviewPanel.shared.orderOut(nil) }
            let panel = ensureCodePanel()
            panel.showRenderedPreview(file, format: format) { [weak self] in
                self?.loadSource(from: file, language: format.sourceLanguage, usesSystemFallback: false)
            }
            presentCodePanel(for: file, relativeTo: window)
        } else if let file = next.urls.first, let language = next.codeLanguage {
            if nativeVisible { native?.orderOut(nil) }
            if archiveVisible && !fromArchivePanel { ArchivePreviewPanel.shared.orderOut(nil) }
            let panel = ensureCodePanel()
            panel.showLoading(language: language)
            presentCodePanel(for: file, relativeTo: window)
            loadSource(from: file, language: language, usesSystemFallback: true)
        } else {
            if archiveVisible && !fromArchivePanel { ArchivePreviewPanel.shared.orderOut(nil) }
            showSystemPreview()
        }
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
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let document = try? CodeDocument.read(file, language: language)
            let tokens = document.map { CodeHighlighter.shared.tokens(for: $0) } ?? []
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == request, let panel = self.codePanel, panel.isVisible else { return }
                if let document {
                    panel.render(document, tokens: tokens)
                } else if usesSystemFallback {
                    self.showSystemPreview()
                } else {
                    panel.showUnavailableSource()
                }
            }
        }
    }

    private func showSystemPreview() {
        codePanel?.orderOut(nil)
        codePanel = nil
        CodeHighlighter.shared.releaseIdleContext()
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { selection.urls.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard selection.urls.indices.contains(index) else { return nil }
        return selection.urls[index] as NSURL
    }
}

private final class CodePreviewPanel: NSPanel {
    private let summary = NSTextField(labelWithString: "")
    private let renderedTools = NSView()
    private let tabs = NSSegmentedControl(labels: [L("网页", "Page"), L("源码", "Source")],
                                          trackingMode: .selectOne, target: nil, action: nil)
    private let browserButton = NSButton(title: L("在浏览器打开", "Open in Browser"), target: nil, action: nil)
    private let scroll = NSTextView.scrollableTextView()
    private var textView: NSTextView { scroll.documentView as! NSTextView }
    private var webPage: HTMLPreviewView?
    private var htmlFile: URL?
    private var loadRenderedSource: (() -> Void)?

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
        let header = NSStackView(views: [summary, renderedTools])
        header.orientation = .horizontal
        header.alignment = .centerY
        summary.font = .systemFont(ofSize: 12, weight: .medium)
        summary.textColor = .secondaryLabelColor
        renderedTools.isHidden = true
        tabs.target = self
        tabs.action = #selector(changeRenderedView)
        tabs.setAccessibilityLabel(L("预览模式", "Preview Mode"))
        browserButton.target = self
        browserButton.action = #selector(openInBrowser)
        browserButton.bezelStyle = .inline
        browserButton.setContentHuggingPriority(.required, for: .horizontal)
        for view in [tabs, browserButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            renderedTools.addSubview(view)
        }
        let divider = NSBox()
        divider.boxType = .separator
        CodePreviewText.configure(textView)
        textView.setAccessibilityLabel(L("源码预览", "Source Code Preview"))
        scroll.autohidesScrollers = true

        for view in [header, divider, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo: renderedTools.leadingAnchor),
            tabs.topAnchor.constraint(equalTo: renderedTools.topAnchor),
            tabs.bottomAnchor.constraint(equalTo: renderedTools.bottomAnchor),
            browserButton.leadingAnchor.constraint(greaterThanOrEqualTo: tabs.trailingAnchor, constant: 12),
            browserButton.trailingAnchor.constraint(equalTo: renderedTools.trailingAnchor),
            browserButton.centerYAnchor.constraint(equalTo: tabs.centerYAnchor),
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
        summary.stringValue = L("正在读取 \(language.title)…", "Reading \(language.title)…")
        textView.string = ""
    }

    func showRenderedPreview(_ file: URL, format: RenderedPreviewFormat, loadSource: @escaping () -> Void) {
        discardRenderedPreview()
        guard let contentView else { return }
        htmlFile = format == .html ? file : nil
        loadRenderedSource = loadSource
        summary.isHidden = true
        renderedTools.isHidden = false
        browserButton.isHidden = format != .html
        tabs.setLabel(format == .html ? L("网页", "Page") : L("预览", "Preview"), forSegment: 0)
        tabs.selectedSegment = 0
        scroll.isHidden = true
        textView.string = L("正在读取源码…", "Reading source…")

        let page = HTMLPreviewView(
            file: file, format: format,
            loadingText: L("正在加载预览…", "Loading preview…"),
            failureText: L("无法预览此文档。", "This document couldn’t be previewed.")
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
        summary.stringValue = document.language.title
        CodePreviewText.render(document, tokens: tokens, in: textView)
    }

    func showUnavailableSource() {
        textView.string = L("源码无法读取，或超过预览的 256 KB 上限。",
                            "The source could not be read or exceeds the 256 KB preview limit.")
    }

    @objc private func changeRenderedView() {
        let showingSource = tabs.selectedSegment == 1
        webPage?.isHidden = showingSource
        scroll.isHidden = !showingSource
        if showingSource {
            let load = loadRenderedSource
            loadRenderedSource = nil
            load?()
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
        loadRenderedSource = nil
        renderedTools.isHidden = true
        summary.isHidden = false
        scroll.isHidden = false
        makeFirstResponder(textView)
    }

    override func orderOut(_ sender: Any?) {
        discardRenderedPreview()
        textView.string = ""
        CodeHighlighter.shared.releaseIdleContext()
        super.orderOut(sender)
    }

    override func close() {
        discardRenderedPreview()
        textView.string = ""
        CodeHighlighter.shared.releaseIdleContext()
        super.close()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty,
           event.keyCode == 49 || event.keyCode == 53 {
            orderOut(nil)
        } else {
            super.sendEvent(event)
        }
    }

}
