import AppKit

/// MorphGlass 风格的可操作结果胶囊内容：一行结果（含路径面包屑）+ 撤销 / 在访达中显示 / 关闭。
struct HUDFileResultContent {
    let symbol: String
    /// 动作短语，例如「已移至」「Moved to」。
    let title: String
    /// 目标位置面包屑，例如「Clients › Juniper Studio › 2026」。
    let breadcrumb: String
    /// 多项目时的数量补充，例如「共 3 项」。
    let countText: String?
    let accent: NSColor
    let undoTitle: String?
    let onUndo: (() -> Void)?
    let revealURLs: [URL]
    let revealTitle: String

    var showsUndo: Bool { onUndo != nil }
    var showsReveal: Bool { !revealURLs.isEmpty }

    var fullText: String {
        var text = title
        if !breadcrumb.isEmpty { text += " " + breadcrumb }
        if let countText, !countText.isEmpty { text += " · " + countText }
        return text
    }
}

enum HUDFileResultKind {
    case move, copy, rename, trash, archive, extract

    var symbol: String {
        switch self {
        case .move: return "arrow.right.circle.fill"
        case .copy: return "doc.on.doc.fill"
        case .rename: return "pencil.circle.fill"
        case .trash: return "trash.fill"
        case .archive: return "doc.zipper"
        case .extract: return "archivebox.fill"
        }
    }

    var accent: NSColor {
        switch self {
        case .copy: return .systemGreen
        case .trash: return .systemOrange
        case .archive, .extract: return .systemGreen
        case .move, .rename: return .controlAccentColor
        }
    }
}

enum HUDPathBreadcrumb {
    static let separator = " › "

    /// 目录（或文件所在目录）的展示组件。家目录折叠为「~」，卷根显示卷名。
    static func components(for url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        let path = url.standardizedFileURL.path
        let homePath = home.standardizedFileURL.path
        var parts = url.standardizedFileURL.pathComponents.filter { $0 != "/" }
        if path == homePath { return ["~"] }
        if homePath != "/", path.hasPrefix(homePath + "/") {
            let homeParts = home.standardizedFileURL.pathComponents.filter { $0 != "/" }
            parts = ["~"] + parts.dropFirst(homeParts.count)
        } else if parts.count >= 2, parts[0] == "Volumes" {
            parts.removeFirst()
        }
        if parts.isEmpty { return [url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent] }
        return parts
    }

    /// 深层路径保留首段与末尾若干段，中间折叠为「…」，保证胶囊窄而可读。
    static func compact(_ parts: [String], maxComponents: Int = 4) -> String {
        guard parts.count > maxComponents, maxComponents >= 2 else {
            return parts.joined(separator: separator)
        }
        let tailCount = maxComponents - 2
        var result = [parts[0], "…"]
        if tailCount > 0 { result += parts.suffix(tailCount) }
        return result.joined(separator: separator)
    }

    static func text(for url: URL, maxComponents: Int = 4) -> String {
        compact(components(for: url), maxComponents: maxComponents)
    }

    /// 多个目标共用同一父目录时显示该目录，否则显示它们共同的上级。
    static func commonDirectory(of urls: [URL]) -> URL? {
        guard let first = urls.first else { return nil }
        var common = first.deletingLastPathComponent().standardizedFileURL.pathComponents
        for url in urls.dropFirst() {
            let parts = url.deletingLastPathComponent().standardizedFileURL.pathComponents
            var index = 0
            while index < common.count, index < parts.count, common[index] == parts[index] { index += 1 }
            common = Array(common.prefix(index))
        }
        let path = common.count <= 1 ? "/" : common.joined(separator: "/").replacingOccurrences(of: "//", with: "/")
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

/// 胶囊内的轻量操作按钮：静止时几乎无底色，悬停时浮现一层干净的淡色胶囊；
/// 颜色在 updateLayer / 外观变化时按当前深浅色重新解析，不再写死 CGColor。
final class HUDActionPillButton: NSButton {
    enum Style { case accent, secondary, close }

    var style: Style = .secondary { didSet { needsDisplay = true } }
    private var isHovering = false { didSet { if oldValue != isHovering { needsDisplay = true } } }
    private var hoverTracking: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var horizontalPadding: CGFloat { style == .close ? 0 : 9 }

    override var intrinsicContentSize: NSSize {
        if style == .close { return NSSize(width: 22, height: 22) }
        let base = super.intrinsicContentSize
        return NSSize(width: ceil(base.width) + horizontalPadding * 2, height: 24)
    }

    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1 : 0.45; needsDisplay = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsDisplay = true
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        super.updateLayer()
        guard let layer else { return }
        let active = isHovering && isEnabled
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = isDarkAppearance
            var fill: NSColor = .clear
            var border: NSColor = .clear
            switch style {
            case .accent:
                let accent = NSColor.controlAccentColor
                fill = accent.withAlphaComponent(active ? (dark ? 0.30 : 0.20) : (dark ? 0.18 : 0.11))
                border = accent.withAlphaComponent(active ? 0.34 : 0.20)
            case .secondary:
                fill = NSColor.labelColor.withAlphaComponent(active ? (dark ? 0.14 : 0.08) : 0)
            case .close:
                fill = NSColor.labelColor.withAlphaComponent(active ? (dark ? 0.16 : 0.09) : 0)
            }
            layer.backgroundColor = fill.cgColor
            layer.borderColor = border.cgColor
            layer.borderWidth = style == .accent ? 0.5 : 0
        }
        let radius = bounds.height > 0 ? bounds.height / 2 : 11
        layer.cornerRadius = radius
        layer.cornerCurve = .continuous
        contentTintColor = resolvedTint(active: active)
    }

    private func resolvedTint(active: Bool) -> NSColor {
        switch style {
        case .accent: return .controlAccentColor
        case .secondary: return active ? .labelColor : .secondaryLabelColor
        case .close: return active ? .labelColor : .secondaryLabelColor
        }
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }
}

/// 顶部液态玻璃胶囊内的单行可操作结果视图。
final class HUDActionPillView: NSView {
    static let height: CGFloat = 40
    static let maxTextWidth: CGFloat = 300
    static let minTextWidth: CGFloat = 60

    private static let leadingInset: CGFloat = 15
    private static let trailingInset: CGFloat = 9
    private static let iconSide: CGFloat = 18
    private static let iconToText: CGFloat = 8
    private static let textToDivider: CGFloat = 12
    private static let dividerToActions: CGFloat = 8
    private static let actionSpacing: CGFloat = 3
    private static let actionsToClose: CGFloat = 4

    let iconView = NSImageView()
    let messageLabel = NSTextField(labelWithString: "")
    let undoButton = HUDActionPillButton()
    let revealButton = HUDActionPillButton()
    let closeButton = HUDActionPillButton()
    let dividerView = NSView()

    var onUndo: (() -> Void)?
    var onReveal: (() -> Void)?
    var onClose: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    private(set) var isPointerInside = false
    private var trackingAreaRef: NSTrackingArea?
    private var textWidthConstraint: NSLayoutConstraint!
    private var content: HUDFileResultContent?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown

        messageLabel.font = .systemFont(ofSize: 13, weight: .medium)
        messageLabel.textColor = .labelColor
        messageLabel.lineBreakMode = .byTruncatingMiddle
        messageLabel.usesSingleLineMode = true
        messageLabel.maximumNumberOfLines = 1
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        dividerView.wantsLayer = true
        dividerView.translatesAutoresizingMaskIntoConstraints = false

        configure(undoButton, title: L("撤销", "Undo"), symbol: "arrow.uturn.backward", action: #selector(undoClicked), style: .accent)
        configure(revealButton, title: L("在访达中显示", "Show in Finder"), symbol: "folder", action: #selector(revealClicked), style: .secondary)
        configure(closeButton, title: "", symbol: "xmark", action: #selector(closeClicked), style: .close)
        closeButton.toolTip = L("关闭", "Dismiss")
        closeButton.setAccessibilityLabel(L("关闭", "Dismiss"))

        let row = NSStackView(views: [iconView, messageLabel, dividerView, undoButton, revealButton, closeButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = Self.actionSpacing
        row.setCustomSpacing(Self.iconToText, after: iconView)
        row.setCustomSpacing(Self.textToDivider, after: messageLabel)
        row.setCustomSpacing(Self.dividerToActions, after: dividerView)
        row.setCustomSpacing(Self.actionsToClose, after: undoButton)
        row.setCustomSpacing(Self.actionsToClose, after: revealButton)
        row.detachesHiddenViews = true
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        textWidthConstraint = messageLabel.widthAnchor.constraint(lessThanOrEqualToConstant: Self.maxTextWidth)
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: Self.iconSide),
            iconView.heightAnchor.constraint(equalToConstant: Self.iconSide),
            dividerView.widthAnchor.constraint(equalToConstant: 1),
            dividerView.heightAnchor.constraint(equalToConstant: 16),
            textWidthConstraint,
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.leadingInset),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.trailingInset),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateDividerColor()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configure(_ button: HUDActionPillButton, title: String, symbol: String, action: Selector, style: HUDActionPillButton.Style) {
        button.style = style
        button.isBordered = false
        button.wantsLayer = true
        button.title = title
        let symbolSize: CGFloat = style == .close ? 10 : 10.5
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title.isEmpty ? nil : title)?
            .withSymbolConfiguration(.init(pointSize: symbolSize, weight: style == .close ? .semibold : .medium))
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        button.imageHugsTitle = true
        button.font = .systemFont(ofSize: 12, weight: style == .accent ? .semibold : .medium)
        button.target = self
        button.action = action
        button.setButtonType(.momentaryChange)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(equalToConstant: style == .close ? 22 : 24).isActive = true
        if style == .close { button.widthAnchor.constraint(equalToConstant: 22).isActive = true }
    }

    private func updateDividerColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dividerView.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(isDarkAppearance ? 0.55 : 0.7).cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateDividerColor()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 动作短语为主、路径面包屑与数量为辅的单行富文本，保持中间截断。
    static func attributedMessage(for content: HUDFileResultContent) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        let text = NSMutableAttributedString(string: content.title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ])
        var tail = ""
        if !content.breadcrumb.isEmpty { tail += "  " + content.breadcrumb }
        if let countText = content.countText, !countText.isEmpty { tail += "  · " + countText }
        if !tail.isEmpty {
            text.append(NSAttributedString(string: tail, attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph
            ]))
        }
        return text
    }

    func configure(with content: HUDFileResultContent) {
        self.content = content
        iconView.image = NSImage(systemSymbolName: content.symbol, accessibilityDescription: content.title)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))
        iconView.contentTintColor = DynamicIslandHUDPalette.dynamicAccent(content.accent)
        messageLabel.attributedStringValue = Self.attributedMessage(for: content)
        messageLabel.toolTip = content.fullText
        messageLabel.setAccessibilityLabel(content.fullText)
        undoButton.isHidden = !content.showsUndo
        undoButton.isEnabled = true
        if let undoTitle = content.undoTitle { undoButton.toolTip = undoTitle }
        revealButton.isHidden = !content.showsReveal
        revealButton.title = content.revealTitle
        revealButton.invalidateIntrinsicContentSize()
        onUndo = content.onUndo
        onReveal = content.revealURLs.isEmpty ? nil : { NSWorkspace.shared.activateFileViewerSelecting(content.revealURLs) }
        needsLayout = true
    }

    /// 胶囊总宽度：内容自适应，文本超出上限时中间截断。
    func preferredWidth() -> CGFloat {
        layoutSubtreeIfNeeded()
        let textWidth = min(Self.maxTextWidth, ceil(messageLabel.intrinsicContentSize.width))
        var width: CGFloat = Self.leadingInset + Self.iconSide + Self.iconToText + max(Self.minTextWidth, textWidth)
        width += Self.textToDivider + 1 + Self.dividerToActions
        let hasUndo = !undoButton.isHidden
        let hasReveal = !revealButton.isHidden
        if hasUndo { width += ceil(undoButton.intrinsicContentSize.width) }
        if hasReveal { width += (hasUndo ? Self.actionsToClose : 0) + ceil(revealButton.intrinsicContentSize.width) }
        if hasReveal { width += Self.actionsToClose }
        else if hasUndo { width += Self.actionsToClose }
        width += 22
        width += Self.trailingInset
        return ceil(width)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        onHoverChanged?(false)
    }

    func resetPointerState() { isPointerInside = false }

    @objc private func undoClicked() {
        guard undoButton.isEnabled else { return }
        undoButton.isEnabled = false
        onUndo?()
        onClose?()
    }

    @objc private func revealClicked() {
        onReveal?()
        onClose?()
    }

    @objc private func closeClicked() {
        onClose?()
    }
}


/// 把一次文件操作的结果整理成顶部可操作胶囊并显示。
@MainActor
enum HUDFileResultPresenter {
    static func countText(_ count: Int) -> String? {
        count > 1 ? L("共 \(count) 项", "\(count) items") : nil
    }

    /// 绑定到刚刚记录的撤销条目；若之后又发生了别的可撤销操作，按钮不会误撤销那一次。
    static func undoForLatestEntry() -> (title: String, action: () -> Void)? {
        let history = FileUndoHistory.shared
        guard let id = history.latestEntryID, history.canUndo(entryID: id) else { return nil }
        let title = history.actionTitle ?? L("撤销", "Undo")
        return (title, { FileUndoHistory.shared.undo(entryID: id, in: nil) })
    }

    static func showTransfer(copy: Bool, destination: URL, destinations: [URL], undoRecorded: Bool) {
        guard !destinations.isEmpty else { return }
        let undo = (!copy && undoRecorded) ? undoForLatestEntry() : nil
        DynamicIslandHUD.shared.showFileResult(
            kind: copy ? .copy : .move,
            title: copy ? L("已复制到", "Copied to") : L("已移至", "Moved to"),
            breadcrumb: HUDPathBreadcrumb.text(for: destination),
            countText: countText(destinations.count),
            undoTitle: undo?.title,
            onUndo: undo?.action,
            revealURLs: destinations
        )
    }

    static func showRename(to renamed: [URL], undoRecorded: Bool = true) {
        guard let first = renamed.first else { return }
        let undo = undoRecorded ? undoForLatestEntry() : nil
        let breadcrumb: String
        if renamed.count == 1 {
            let parent = HUDPathBreadcrumb.text(for: first.deletingLastPathComponent())
            breadcrumb = parent + HUDPathBreadcrumb.separator + first.lastPathComponent
        } else {
            breadcrumb = HUDPathBreadcrumb.text(for: HUDFileResultPresenter.commonParent(renamed))
        }
        DynamicIslandHUD.shared.showFileResult(
            kind: .rename,
            title: renamed.count == 1 ? L("已重命名为", "Renamed to") : L("已重命名于", "Renamed in"),
            breadcrumb: breadcrumb,
            countText: countText(renamed.count),
            undoTitle: undo?.title,
            onUndo: undo?.action,
            revealURLs: renamed
        )
    }

    static func showTrash(changes: [FileChange]) {
        guard !changes.isEmpty else { return }
        let undo = undoForLatestEntry()
        let originals = changes.map(\.original)
        DynamicIslandHUD.shared.showFileResult(
            kind: .trash,
            title: L("已移至废纸篓", "Moved to Trash"),
            breadcrumb: HUDPathBreadcrumb.text(for: commonParent(originals)),
            countText: countText(changes.count),
            undoTitle: undo?.title,
            onUndo: undo?.action,
            revealURLs: changes.map(\.current),
            revealTitle: L("在废纸篓中显示", "Show in Trash")
        )
    }

    static func showArchive(extract: Bool, results: [URL]) {
        guard let first = results.first else { return }
        let directory = first.deletingLastPathComponent()
        DynamicIslandHUD.shared.showFileResult(
            kind: extract ? .extract : .archive,
            title: extract ? L("已解压到", "Extracted to") : L("已创建于", "Created in"),
            breadcrumb: HUDPathBreadcrumb.text(for: directory)
                + (results.count == 1 ? HUDPathBreadcrumb.separator + first.lastPathComponent : ""),
            countText: countText(results.count),
            revealURLs: results
        )
    }

    private static func commonParent(_ urls: [URL]) -> URL {
        HUDPathBreadcrumb.commonDirectory(of: urls) ?? urls[0].deletingLastPathComponent()
    }
}

