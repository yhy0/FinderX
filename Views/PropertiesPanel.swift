import AppKit
import Foundation

final class PropertiesPanel {
    private static var activePanels: [NSWindow] = []

    static func show(for urls: [URL], relativeTo parentWindow: NSWindow?) {
        guard let url = urls.first else { return }
        guard urls.count > 1 else {
            show(for: url, relativeTo: parentWindow)
            return
        }
        let alert = NSAlert()
        alert.messageText = L("\(urls.count) 个项目的简介", "Info for \(urls.count) Items")
        let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.count
        let files = urls.count - folders
        alert.informativeText = L("\(files) 个文件，\(folders) 个文件夹", "\(files) files, \(folders) folders")
        alert.addButton(withTitle: L("完成", "Done"))
        if let parentWindow, parentWindow.attachedSheet == nil { alert.beginSheetModal(for: parentWindow) }
        else { alert.runModal() }
    }

    private static func show(for url: URL, relativeTo parentWindow: NSWindow?) {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 340),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = L("\(url.lastPathComponent) 简介", "\(url.lastPathComponent) Info")
        panel.isReleasedWhenClosed = false
        panel.level = .floating

        let contentView = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
        contentView.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = contentView

        let iconView = NSImageView()
        iconView.image = NSWorkspace.shared.icon(forFile: url.path)
        iconView.image?.size = NSSize(width: 48, height: 48)
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = NSTextField(labelWithString: url.lastPathComponent)
        nameLabel.font = .boldSystemFont(ofSize: 15)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        let values = try? url.resourceValues(forKeys: [
            .localizedTypeDescriptionKey,
            .isDirectoryKey,
            .isPackageKey,
            .fileSizeKey,
            .totalFileSizeKey,
            .creationDateKey,
            .contentModificationDateKey
        ])
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
        let kindStr = values?.localizedTypeDescription ?? (isDir ? "文件夹" : "文件")
        let kindLabel = NSTextField(labelWithString: kindStr)
        kindLabel.font = .systemFont(ofSize: 12)
        kindLabel.textColor = .secondaryLabelColor
        kindLabel.translatesAutoresizingMaskIntoConstraints = false

        let df = DateFormatter()
        df.dateFormat = "yyyy/MM/dd HH:mm:ss"

        let sizeStr: String
        if isDir {
            let count = (try? FileManager.default.contentsOfDirectory(atPath: url.path).count) ?? 0
            sizeStr = "包含 \(count) 个项目"
        } else {
            let bytes = Int64(values?.totalFileSize ?? values?.fileSize ?? 0)
            sizeStr = "\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) (\(bytes) 字节)"
        }

        let createdStr = values?.creationDate.map { df.string(from: $0) } ?? "--"
        let modifiedStr = values?.contentModificationDate.map { df.string(from: $0) } ?? "--"
        let permNum = (attrs?[.posixPermissions] as? NSNumber)?.intValue
        let permStr = permNum.map { String(format: "%03o", $0) } ?? "--"

        let tagNames = FinderTagStore.tags(for: url)
        let rows: [(String, String)] = [
            (L("标签", "Tags"), tagNames.isEmpty ? "—" : tagNames.joined(separator: ", ")),
            ("位置：", url.deletingLastPathComponent().path),
            ("完整路径：", url.path),
            ("大小：", sizeStr),
            ("创建时间：", createdStr),
            ("修改时间：", modifiedStr),
            ("权限 (POSIX)：", permStr)
        ]

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (label, value) in rows {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = 8

            let keyField = NSTextField(labelWithString: label)
            keyField.font = .systemFont(ofSize: 12, weight: .medium)
            keyField.textColor = .secondaryLabelColor
            keyField.alignment = .right
            keyField.setContentHuggingPriority(.required, for: .horizontal)
            keyField.widthAnchor.constraint(equalToConstant: 92).isActive = true

            let valField = NSTextField(wrappingLabelWithString: value)
            valField.font = .systemFont(ofSize: 12)
            valField.isSelectable = true
            valField.maximumNumberOfLines = 3
            valField.lineBreakMode = .byTruncatingMiddle

            row.addArrangedSubview(keyField)
            row.addArrangedSubview(valField)
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(iconView)
        contentView.addSubview(nameLabel)
        contentView.addSubview(kindLabel)
        contentView.addSubview(separator)
        contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            iconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            iconView.widthAnchor.constraint(equalToConstant: 48),
            iconView.heightAnchor.constraint(equalToConstant: 48),

            nameLabel.topAnchor.constraint(equalTo: iconView.topAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),

            kindLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 4),
            kindLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            kindLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),

            separator.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 14),
            separator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            stack.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -16)
        ])

        if let parent = parentWindow {
            let parentFrame = parent.frame
            let x = parentFrame.midX - panel.frame.width / 2
            let y = parentFrame.midY - panel.frame.height / 2
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            panel.center()
        }

        activePanels.removeAll { !$0.isVisible }
        activePanels.append(panel)
        panel.makeKeyAndOrderFront(nil)
    }
}
