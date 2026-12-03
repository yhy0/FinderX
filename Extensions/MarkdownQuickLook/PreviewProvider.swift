import QuickLookUI
import UniformTypeIdentifiers

final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(
        for request: QLFilePreviewRequest, completionHandler handler: @escaping (QLPreviewReply?, Error?) -> Void
    ) {
        let url = request.fileURL
        let reply = QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 770, height: 550)) { _ in
            guard let page = MarkdownPreview.page(for: url) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return Data(page.utf8)
        }
        handler(reply, nil)
    }
}
