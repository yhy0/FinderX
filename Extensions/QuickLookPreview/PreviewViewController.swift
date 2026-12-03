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
            let language = CodeLanguage(filename: url.lastPathComponent)
            let document = language.flatMap { try? CodeDocument.read(url, language: $0) }
            let tokens = document.map { CodeHighlighter.shared.tokens(for: $0) } ?? []
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == request else {
                    completionHandler(CocoaError(.userCancelled))
                    return
                }
                if let document {
                    CodePreviewText.render(document, tokens: tokens, in: textView)
                } else {
                    textView.string = NSLocalizedString(
                        "The source could not be read or exceeds the 256 KB preview limit.", comment: "Quick Look failure"
                    )
                }
                completionHandler(nil)
            }
        }
    }
}
