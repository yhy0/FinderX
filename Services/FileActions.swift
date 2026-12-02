import AppKit

@MainActor
enum FileActions {
    static func open(_ items: [FileItem], navigate: (URL) -> Void) {
        for item in items {
            if item.isNavigableFolder { navigate(item.url) }
            else { NSWorkspace.shared.open(item.url) }
        }
    }

    static func copyPaths(_ urls: [URL], namesOnly: Bool = false) -> String? {
        guard let first = urls.first else { return nil }
        FileOperations.copyPathsToPasteboard(urls, namesOnly: namesOnly)
        if urls.count == 1 {
            let name = namesOnly ? first.lastPathComponent : first.path
            return L("已复制 \(name)", "Copied \(name)")
        }
        return namesOnly
            ? L("已复制 \(urls.count) 个文件名", "Copied \(urls.count) filenames")
            : L("已复制 \(urls.count) 个路径", "Copied \(urls.count) paths")
    }

    static func revealInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        AppDelegate.temporarilyAllowNativeFinder()
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    static func openTerminal(for selectedFolder: FileItem?, fallback: URL) {
        let directory = selectedFolder.flatMap { $0.isNavigableFolder ? $0.url : nil } ?? fallback
        FileOperations.openInTerminal(directory: directory)
    }
}
