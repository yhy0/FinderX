import AppKit
import WebKit

enum RenderedPreviewFormat {
    case html
    case markdown

    init?(file: URL) {
        guard file.isFileURL, !file.hasDirectoryPath else { return nil }
        switch file.pathExtension.lowercased() {
        case "html", "htm", "xhtml": self = .html
        case "md", "markdown": self = .markdown
        default: return nil
        }
    }

    var sourceLanguage: CodeLanguage { self == .markdown ? .markdown : .xml }
}

@MainActor
final class HTMLPreviewView: NSView, WKNavigationDelegate {
    private static let localOnly = Task { @MainActor in
        try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "FinderX.LocalPreview",
            encodedContentRuleList: """
                [
                  {"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}},
                  {"trigger":{"url-filter":"^wss?:"},"action":{"type":"block"}},
                  {"trigger":{"url-filter":"^ftp:"},"action":{"type":"block"}}
                ]
                """
        )
    }

    private let file: URL
    private let format: RenderedPreviewFormat
    private let webView: WKWebView
    private let status: NSTextField
    private let failureText: String
    private var loading: Task<Void, Never>?

    init(
        file: URL, format: RenderedPreviewFormat,
        loadingText: String, failureText: String
    ) {
        let document = file.standardizedFileURL
        self.file = document
        self.format = format
        self.failureText = failureText
        status = NSTextField(wrappingLabelWithString: loadingText)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        webView.navigationDelegate = self
        webView.setAccessibilityLabel(format == .markdown ? "Markdown" : "HTML")
        status.alignment = .center
        status.textColor = .secondaryLabelColor
        webView.isHidden = true

        for view in [webView, status] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
            status.centerXAnchor.constraint(equalTo: centerXAnchor),
            status.centerYAnchor.constraint(equalTo: centerYAnchor),
            status.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -36)
        ])

        loading = Task { [weak self] in
            let directory = document.deletingLastPathComponent()
            switch format {
            case .html:
                let rules = await Self.localOnly.value
                guard !Task.isCancelled else { return }
                guard let rules else {
                    self?.showFailure()
                    return
                }
                self?.webView.configuration.userContentController.add(rules)
                self?.webView.loadFileURL(document, allowingReadAccessTo: directory)
            case .markdown:
                let html = await Task.detached(priority: .userInitiated) { MarkdownPreview.page(for: document) }.value
                guard !Task.isCancelled, let self else { return }
                guard let html else {
                    showFailure()
                    return
                }
                webView.loadHTMLString(html, baseURL: directory)
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    func stop() {
        loading?.cancel()
        loading = nil
        webView.navigationDelegate = nil
        webView.stopLoading()
        webView.configuration.userContentController.removeAllContentRuleLists()
        webView.loadHTMLString("", baseURL: nil)
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let target = navigationAction.request.url
        let pageURL = format == .markdown ? file.deletingLastPathComponent() : file
        let samePage = target?.isFileURL == true && target?.standardizedFileURL.path == pageURL.path
        decisionHandler(samePage && navigationAction.targetFrame?.isMainFrame == true ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        status.isHidden = true
        webView.isHidden = false
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showFailure()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showFailure()
    }

    private func showFailure() {
        webView.isHidden = true
        status.isHidden = false
        status.stringValue = failureText
    }
}
