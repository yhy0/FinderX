import AppKit
import QuickLookUI

final class PreviewViewController: NSViewController, QLPreviewingController {
    private let scroll = NSTextView.scrollableTextView()
    private var textView: NSTextView { scroll.documentView as! NSTextView }
    private var generation = 0

    override func loadView() {
        CodePreviewText.configure(textView)
        scroll.autohidesScrollers = true
        view = scroll
        preferredContentSize = NSSize(width: 770, height: 550)
    }

    func preparePreviewOfFile(at url: URL, completionHandler: @escaping (Error?) -> Void) {
        _ = view
        generation += 1
        let request = generation
        textView.string = ""
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ext = url.pathExtension.lowercased()
            let language = CodeLanguage(filename: url.lastPathComponent)
            let rawDocument = language.flatMap { try? CodeDocument.read(url, language: $0) }
            let displayDocument: CodeDocument?
            if let doc = rawDocument {
                if ext == "jsonl" || ext == "ndjson" {
                    let formatted = JSONLPreview.formattedPlainText(for: doc)
                    displayDocument = CodeDocument(
                        language: .json,
                        text: formatted,
                        totalBytes: doc.totalBytes,
                        loadedBytes: doc.loadedBytes,
                        isTruncated: doc.isTruncated
                    )
                } else if doc.isTruncated {
                    let notice = "\n\n// — 已流式预览前 \(doc.formattedByteProgress) —"
                    displayDocument = CodeDocument(
                        language: doc.language,
                        text: doc.text + notice,
                        totalBytes: doc.totalBytes,
                        loadedBytes: doc.loadedBytes,
                        isTruncated: true
                    )
                } else {
                    displayDocument = doc
                }
            } else {
                displayDocument = nil
            }
            let tokens = displayDocument.map { CodeHighlighter.shared.tokens(for: $0) } ?? []
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == request else {
                    completionHandler(CocoaError(.userCancelled))
                    return
                }
                if let displayDocument {
                    CodePreviewText.render(displayDocument, tokens: tokens, in: textView)
                } else {
                    textView.string = NSLocalizedString(
                        "The source could not be read (it may be binary or non-UTF-8).", comment: "Quick Look failure"
                    )
                }
                completionHandler(nil)
            }
        }
    }
}
