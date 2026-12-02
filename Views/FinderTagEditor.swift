import AppKit

final class FinderTagEditor: NSObject, NSTokenFieldDelegate {
    static func present(for urls: [URL], in window: NSWindow, completion: @escaping (Error?) -> Void) {
        guard let first = urls.first else { return }
        let firstTags = FinderTagStore.tags(for: first)
        let common = urls.dropFirst().reduce(Set(firstTags)) { accumulated, url in
            accumulated.intersection(FinderTagStore.tags(for: url))
        }

        let editor = FinderTagEditor()
        let alert = NSAlert()
        alert.messageText = L("编辑标签", "Edit Tags")
        alert.informativeText = urls.count == 1 ? first.lastPathComponent
            : L("编辑 \(urls.count) 个项目的共同标签。", "Edit the shared tags for \(urls.count) items.")
        alert.addButton(withTitle: L("保存", "Save"))
        alert.addButton(withTitle: L("取消", "Cancel"))

        let field = NSTokenField(frame: NSRect(x: 0, y: 0, width: 370, height: 27))
        field.tokenizingCharacterSet = CharacterSet(charactersIn: ",，")
        field.placeholderString = L("输入或选择标签", "Type or choose a tag")
        field.setAccessibilityLabel(L("标签", "Tags"))
        field.delegate = editor
        field.objectValue = firstTags.filter(common.contains)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        alert.beginSheetModal(for: window) { [editor] result in
            withExtendedLifetime(editor) {
                guard result == .alertFirstButtonReturn else { return }
                alert.window.makeFirstResponder(nil)
                let raw = field.objectValue as? [String] ?? []
                var seen = Set<String>()
                let names = raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && !$0.contains("\0") && seen.insert($0).inserted }
                let added = names.filter { !common.contains($0) }
                let removed = common.subtracting(names)
                do {
                    try FinderTagStore.applyEdits(added: added, removed: removed, to: urls)
                    completion(nil)
                } catch {
                    completion(error)
                }
            }
        }
    }

    func tokenField(
        _ tokenField: NSTokenField, completionsForSubstring substring: String, indexOfToken tokenIndex: Int,
        indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?
    ) -> [Any]? {
        FinderTagStore.allTags().map(\.name).filter { $0.localizedCaseInsensitiveContains(substring) }
    }
}
