import AppKit
import QuickLookUI

struct PreviewSelection: Equatable {
    let urls: [URL]

    init(_ urls: [URL]) { self.urls = urls.map(\.standardizedFileURL) }

    var codeLanguage: CodeLanguage? {
        guard urls.count == 1, let file = urls.first else { return nil }
        return CodeLanguage(filename: file.lastPathComponent)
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
    private lazy var codePanel = CodePreviewPanel()

    func isPreviewWindow(_ window: NSWindow?, openedFrom source: NSWindow) -> Bool {
        guard sourceWindow === source, let window else { return false }
        if window === codePanel { return true }
        return (window as? QLPreviewPanel)?.dataSource === self
    }

    func toggle(_ urls: [URL], relativeTo window: NSWindow?) {
        let next = PreviewSelection(urls)
        guard !next.urls.isEmpty else { return }

        let native = QLPreviewPanel.sharedPreviewPanelExists() ? QLPreviewPanel.shared() : nil
        let nativeVisible = native?.isVisible == true && native?.dataSource === self
        let shouldClose = next.shouldClose(previous: selection, isVisible: codePanel.isVisible || nativeVisible)
        generation += 1

        if shouldClose {
            codePanel.orderOut(nil)
            if nativeVisible { native?.orderOut(nil) }
            return
        }

        selection = next
        sourceWindow = window
        if let file = next.urls.first, let language = next.codeLanguage {
            if nativeVisible { native?.orderOut(nil) }
            showCode(at: file, language: language, relativeTo: window)
        } else {
            showSystemPreview()
        }
    }

    private func showCode(at file: URL, language: CodeLanguage, relativeTo window: NSWindow?) {
        let request = generation
        codePanel.title = file.lastPathComponent
        codePanel.showLoading(language: language)
        if !codePanel.isVisible {
            if let window {
                let x = window.frame.midX - codePanel.frame.width / 2
                let y = window.frame.midY - codePanel.frame.height / 2
                codePanel.setFrameOrigin(NSPoint(x: x, y: y))
            } else {
                codePanel.center()
            }
        }
        codePanel.makeKeyAndOrderFront(nil)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let document = try? CodeDocument.read(file, language: language)
            let tokens = document.map { CodeHighlighter.shared.tokens(for: $0) } ?? []
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == request, self.codePanel.isVisible else { return }
                if let document {
                    self.codePanel.render(document, tokens: tokens)
                } else {
                    self.showSystemPreview()
                }
            }
        }
    }

    private func showSystemPreview() {
        codePanel.orderOut(nil)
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
    private let scroll = NSTextView.scrollableTextView()
    private var textView: NSTextView { scroll.documentView as! NSTextView }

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
        let divider = NSBox()
        divider.boxType = .separator
        textView.isEditable = false
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 16, height: 12)
        textView.setAccessibilityLabel(L("源码预览", "Source Code Preview"))
        scroll.autohidesScrollers = true

        for view in [summary, divider, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            summary.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            summary.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            summary.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            divider.topAnchor.constraint(equalTo: summary.bottomAnchor, constant: 10),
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
        summary.stringValue = L("正在读取 \(language.title)…", "Reading \(language.title)…")
        textView.string = ""
    }

    func render(_ document: CodeDocument, tokens: [CodeToken]) {
        summary.stringValue = document.language.title
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let text = NSMutableAttributedString(string: document.text, attributes: [
            .font: font, .foregroundColor: NSColor.textColor
        ])
        for token in tokens { text.addAttribute(.foregroundColor, value: color(for: token.kind), range: token.range) }
        textView.textStorage?.setAttributedString(text)
        textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty,
           event.keyCode == 49 || event.keyCode == 53 {
            orderOut(nil)
        } else {
            super.sendEvent(event)
        }
    }

    private func color(for token: CodeToken.Kind) -> NSColor {
        switch token {
        case .keyword: return .systemPurple
        case .string: return .systemRed
        case .comment: return .secondaryLabelColor
        case .number: return .systemBlue
        case .name: return .systemTeal
        case .meta: return .systemOrange
        }
    }
}
