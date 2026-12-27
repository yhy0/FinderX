import AppKit
import WebKit

enum RenderedPreviewFormat {
    case html
    case markdown
    case jsonl

    init?(file: URL) {
        guard file.isFileURL, !file.hasDirectoryPath else { return nil }
        switch file.pathExtension.lowercased() {
        case "html", "htm", "xhtml": self = .html
        case "md", "markdown": self = .markdown
        case "jsonl", "ndjson": self = .jsonl
        default: return nil
        }
    }

    var sourceLanguage: CodeLanguage {
        switch self {
        case .markdown: return .markdown
        case .jsonl: return .json
        case .html: return .xml
        }
    }

    var displayTitle: String {
        switch self {
        case .html: return "HTML"
        case .markdown: return "Markdown"
        case .jsonl: return "JSONL"
        }
    }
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

    private let file: URL?
    private let baseDirectory: URL?
    private let format: RenderedPreviewFormat
    private let webView: WKWebView
    private let status: NSTextField
    private let failureText: String
    private var loading: Task<Void, Never>?
    private var markdownDocument: CodeDocument?
    private var jsonlState: JSONLPreviewState?
    private var isLoadingMore = false

    var onStreamStateChanged: ((CodeDocument, Int?, Bool) -> Void)?

    convenience init(
        file: URL, format: RenderedPreviewFormat,
        loadingText: String, failureText: String,
        onStreamStateChanged: ((CodeDocument, Int?, Bool) -> Void)? = nil
    ) {
        self.init(
            file: file.standardizedFileURL,
            markdownText: nil,
            baseDirectory: file.standardizedFileURL.deletingLastPathComponent(),
            format: format,
            loadingText: loadingText,
            failureText: failureText,
            onStreamStateChanged: onStreamStateChanged
        )
    }

    convenience init(
        markdownText: String, baseDirectory: URL?,
        loadingText: String, failureText: String
    ) {
        self.init(
            file: nil,
            markdownText: markdownText,
            baseDirectory: baseDirectory?.standardizedFileURL,
            format: .markdown,
            loadingText: loadingText,
            failureText: failureText,
            onStreamStateChanged: nil
        )
    }

    private init(
        file: URL?, markdownText: String?, baseDirectory: URL?,
        format: RenderedPreviewFormat,
        loadingText: String, failureText: String,
        onStreamStateChanged: ((CodeDocument, Int?, Bool) -> Void)?
    ) {
        self.file = file
        self.baseDirectory = baseDirectory
        self.format = format
        self.failureText = failureText
        self.onStreamStateChanged = onStreamStateChanged
        status = NSTextField(wrappingLabelWithString: loadingText)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        webView.navigationDelegate = self
        webView.setAccessibilityLabel(format.displayTitle)
        if format != .html {
            webView.setValue(false, forKey: "drawsBackground")
            webView.underPageBackgroundColor = .clear
        }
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
            switch format {
            case .html:
                guard let document = file else {
                    self?.showFailure()
                    return
                }
                let directory = document.deletingLastPathComponent()
                let rules = await Self.localOnly.value
                guard !Task.isCancelled else { return }
                guard let rules else {
                    self?.showFailure()
                    return
                }
                self?.webView.configuration.userContentController.add(rules)
                self?.webView.loadFileURL(document, allowingReadAccessTo: directory)
            case .markdown:
                let result: (html: String, doc: CodeDocument?)?
                if let text = markdownText {
                    result = await Self.runPreviewWorker {
                        guard !Task.isCancelled, let html = MarkdownPreview.page(forMarkdown: text, baseDirectory: baseDirectory) else { return nil }
                        return (html, nil)
                    }
                } else if let documentURL = file {
                    result = await Self.runPreviewWorker {
                        guard !Task.isCancelled, let doc = try? CodeDocument.read(documentURL, language: .markdown),
                              let html = MarkdownPreview.page(for: doc, baseDirectory: baseDirectory)
                        else { return nil }
                        return (html, doc)
                    }
                } else {
                    result = nil
                }
                guard !Task.isCancelled, let self else { return }
                guard let result else {
                    showFailure()
                    return
                }
                markdownDocument = result.doc
                if let doc = result.doc {
                    onStreamStateChanged?(doc, nil, doc.loadedBytes >= Int64(CodeDocument.maximumRenderedPreviewBytes))
                }
                webView.loadHTMLString(result.html, baseURL: baseDirectory)
            case .jsonl:
                guard let documentURL = file else {
                    self?.showFailure()
                    return
                }
                let result: (html: String, state: JSONLPreviewState)? = await Self.runPreviewWorker {
                    guard !Task.isCancelled, let state = JSONLPreview.loadInitial(from: documentURL) else { return nil }
                    return (JSONLPreview.renderHTML(for: state), state)
                }
                guard !Task.isCancelled, let self else { return }
                guard let result else {
                    showFailure()
                    return
                }
                jsonlState = result.state
                onStreamStateChanged?(result.state.document, result.state.records.count,
                    result.state.document.loadedBytes >= Int64(CodeDocument.maximumRenderedPreviewBytes)
                    || result.state.totalPhysicalLinesLoaded >= JSONLPreview.maximumPreviewRecords)
                webView.loadHTMLString(result.html, baseURL: nil)
            }
        }
    }

    private nonisolated static func runPreviewWorker<T>(_ work: @escaping @Sendable () -> T) async -> T {
        let worker = Task.detached(priority: .userInitiated) { work() }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }

    required init?(coder: NSCoder) { nil }

    func loadMore() {
        guard !isLoadingMore, let documentURL = file else { return }
        switch format {
        case .html:
            return
        case .markdown:
            guard let current = markdownDocument, current.isTruncated else { return }
            let remaining = CodeDocument.maximumRenderedPreviewBytes - Int(current.loadedBytes)
            guard remaining > 0 else { return }
            isLoadingMore = true
            let baseDir = baseDirectory
            loading = Task { [weak self] in
                let result: (html: String, doc: CodeDocument)? = await Self.runPreviewWorker {
                    guard !Task.isCancelled, let next = try? CodeDocument.read(
                        documentURL,
                        language: .markdown,
                        maxBytes: min(remaining, CodeDocument.defaultChunkBytes),
                        offset: UInt64(current.loadedBytes),
                        expectedVersion: current.sourceVersion
                    ), let merged = try? current.appending(next) else { return nil }
                    guard !Task.isCancelled, let html = MarkdownPreview.page(for: merged, baseDirectory: baseDir) else { return nil }
                    return (html, merged)
                }
                guard !Task.isCancelled, let self else { return }
                isLoadingMore = false
                guard let result else {
                    onStreamStateChanged?(current, nil, false)
                    return
                }
                guard result.doc.loadedBytes > current.loadedBytes else {
                    onStreamStateChanged?(current, nil, true)
                    return
                }
                markdownDocument = result.doc
                onStreamStateChanged?(result.doc, nil, result.doc.loadedBytes >= Int64(CodeDocument.maximumRenderedPreviewBytes))
                webView.loadHTMLString(result.html, baseURL: baseDir)
            }
        case .jsonl:
            guard let current = jsonlState, current.document.isTruncated,
                  current.totalPhysicalLinesLoaded < JSONLPreview.maximumPreviewRecords else { return }
            let remaining = CodeDocument.maximumRenderedPreviewBytes - Int(current.document.loadedBytes)
            guard remaining > 0 else { return }
            isLoadingMore = true
            loading = Task { [weak self] in
                let result: (html: String, state: JSONLPreviewState)? = await Self.runPreviewWorker {
                    guard !Task.isCancelled, let nextState = JSONLPreview.loadMore(from: documentURL, state: current,
                        maxBytes: min(remaining, CodeDocument.defaultChunkBytes)) else { return nil }
                    return (JSONLPreview.renderHTML(for: nextState), nextState)
                }
                guard !Task.isCancelled, let self else { return }
                isLoadingMore = false
                guard let result else {
                    onStreamStateChanged?(current.document, current.records.count, false)
                    return
                }
                guard result.state.document.loadedBytes > current.document.loadedBytes else {
                    onStreamStateChanged?(current.document, current.records.count, true)
                    return
                }
                jsonlState = result.state
                onStreamStateChanged?(result.state.document, result.state.records.count,
                    result.state.document.loadedBytes >= Int64(CodeDocument.maximumRenderedPreviewBytes)
                    || result.state.totalPhysicalLinesLoaded >= JSONLPreview.maximumPreviewRecords)
                webView.loadHTMLString(result.html, baseURL: nil)
            }
        }
    }

    /// Checks whether the rendered page is at the scroll boundary (or non-scrollable) in `delta` (-1 = up, +1 = down).
    func checkAtScrollBoundary(delta: Int, completion: @escaping (Bool) -> Void) {
        guard !webView.isHidden else {
            completion(true)
            return
        }
        let js = """
        (function() {
          var el = document.scrollingElement || document.documentElement || document.body;
          if (!el) return [0, 0, 0];
          return [el.scrollTop || 0, el.clientHeight || window.innerHeight || 0, el.scrollHeight || 0];
        })()
        """
        webView.evaluateJavaScript(js) { result, _ in
            guard let arr = result as? [NSNumber], arr.count == 3 else {
                completion(true)
                return
            }
            let scrollTop = arr[0].doubleValue
            let clientHeight = arr[1].doubleValue
            let scrollHeight = arr[2].doubleValue
            let maxScroll = max(0, scrollHeight - clientHeight)
            if maxScroll <= 2.0 {
                completion(true)
            } else if delta < 0 {
                completion(scrollTop <= 2.0)
            } else {
                completion(scrollTop >= maxScroll - 2.0)
            }
        }
    }

    func scrollBy(delta: Int) {
        guard !webView.isHidden else { return }
        let offset = delta * 72
        webView.evaluateJavaScript("window.scrollBy(0, \(offset));", completionHandler: nil)
    }

    func stop() {
        loading?.cancel()
        loading = nil
        isLoadingMore = false
        markdownDocument = nil
        jsonlState = nil
        onStreamStateChanged = nil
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
        if format == .markdown || format == .jsonl {
            if format == .markdown, let dir = baseDirectory {
                let samePage = target?.isFileURL == true && target?.standardizedFileURL.path == dir.path
                decisionHandler(samePage && navigationAction.targetFrame?.isMainFrame == true ? .allow : .cancel)
            } else {
                let isBlank = target == nil || target?.absoluteString == "about:blank"
                decisionHandler(isBlank && navigationAction.targetFrame?.isMainFrame == true ? .allow : .cancel)
            }
            return
        }
        guard let file else {
            decisionHandler(.cancel)
            return
        }
        let samePage = target?.isFileURL == true && target?.standardizedFileURL.path == file.path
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
