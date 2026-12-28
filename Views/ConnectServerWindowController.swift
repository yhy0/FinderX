import AppKit
import Foundation

/// Native Finder-style "Connect to Server" (⌘K) window supporting SMB, WebDAV, NFS, AFP, and read-only FTP.
@MainActor
final class ConnectServerWindowController: NSWindowController,
                                           NSWindowDelegate,
                                           NSTableViewDataSource,
                                           NSTableViewDelegate,
                                           NSTextFieldDelegate {
    static let shared = ConnectServerWindowController()

    private var onMounted: ((URL) -> Void)?

    private let addressField = NSTextField()
    private let addFavoriteButton = NSButton()
    private let recentsButton = NSButton()
    private let favoritesTable = NSTableView()
    private let favoritesScroll = GlassScrollView()
    private let removeFavoriteButton = NSButton()
    private let hintLabel = NSTextField(labelWithString: "")
    private let statusSpinner = NSProgressIndicator()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let cancelButton = NSButton()
    private let connectButton = NSButton()

    private var favorites: [String] = []
    private var isConnecting = false
    private var requestGeneration = 0

    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = L("连接服务器", "Connect to Server")
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        super.init(window: panel)
        panel.delegate = self
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present(onMounted: @escaping (URL) -> Void) {
        // A new invocation must not inherit the previous window's active request or credentials.
        requestGeneration &+= 1
        if isConnecting {
            NetworkServerService.shared.cancelActiveMount()
            setConnecting(false)
        }
        redactAddressField()
        self.onMounted = onMounted
        refreshLocalization()
        reloadFavorites()
        if addressField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let last = NetworkServerService.shared.recentServers.first ?? favorites.first {
            addressField.stringValue = last
        }
        statusLabel.stringValue = ""
        statusLabel.isHidden = true
        updateButtons()

        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeFirstResponder(addressField)
        addressField.selectText(nil)
    }

    // MARK: - UI Setup

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let titleLabel = NSTextField(labelWithString: L("服务器地址：", "Server Address:"))
        titleLabel.identifier = NSUserInterfaceItemIdentifier("ServerAddressLabel")
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        addressField.placeholderString = "smb://192.168.1.10/Share"
        addressField.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body)
        addressField.delegate = self
        addressField.target = self
        addressField.action = #selector(connectClicked)
        addressField.translatesAutoresizingMaskIntoConstraints = false

        addFavoriteButton.bezelStyle = .rounded
        addFavoriteButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: L("添加到常用服务器", "Add to Favorite Servers"))
        addFavoriteButton.imagePosition = .imageOnly
        addFavoriteButton.toolTip = L("添加到常用服务器", "Add to Favorite Servers")
        addFavoriteButton.target = self
        addFavoriteButton.action = #selector(addFavoriteClicked)
        addFavoriteButton.translatesAutoresizingMaskIntoConstraints = false

        recentsButton.bezelStyle = .rounded
        recentsButton.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: L("最近使用的服务器", "Recent Servers"))
        recentsButton.imagePosition = .imageOnly
        recentsButton.toolTip = L("最近使用的服务器", "Recent Servers")
        recentsButton.target = self
        recentsButton.action = #selector(showRecentsMenu(_:))
        recentsButton.translatesAutoresizingMaskIntoConstraints = false

        let favHeader = NSTextField(labelWithString: L("常用服务器：", "Favorite Servers:"))
        favHeader.identifier = NSUserInterfaceItemIdentifier("FavoriteServersLabel")
        favHeader.font = .systemFont(ofSize: 12, weight: .medium)
        favHeader.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ServerURLCol"))
        col.resizingMask = .autoresizingMask
        favoritesTable.addTableColumn(col)
        favoritesTable.headerView = nil
        favoritesTable.rowHeight = 26
        favoritesTable.usesAlternatingRowBackgroundColors = true
        favoritesTable.allowsEmptySelection = true
        favoritesTable.allowsMultipleSelection = false
        favoritesTable.dataSource = self
        favoritesTable.delegate = self
        favoritesTable.target = self
        favoritesTable.doubleAction = #selector(favoritesDoubleClicked)

        favoritesScroll.documentView = favoritesTable
        favoritesScroll.borderType = .bezelBorder
        favoritesScroll.hasVerticalScroller = true
        favoritesScroll.autohidesScrollers = true
        favoritesScroll.translatesAutoresizingMaskIntoConstraints = false

        removeFavoriteButton.bezelStyle = .rounded
        removeFavoriteButton.image = NSImage(systemSymbolName: "minus", accessibilityDescription: L("移除选中的常用服务器", "Remove Selected Favorite"))
        removeFavoriteButton.imagePosition = .imageOnly
        removeFavoriteButton.toolTip = L("移除选中的常用服务器", "Remove Selected Favorite")
        removeFavoriteButton.target = self
        removeFavoriteButton.action = #selector(removeFavoriteClicked)
        removeFavoriteButton.translatesAutoresizingMaskIntoConstraints = false

        hintLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.lineBreakMode = .byTruncatingTail
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        statusSpinner.style = .spinning
        statusSpinner.controlSize = .small
        statusSpinner.isDisplayedWhenStopped = false
        statusSpinner.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.maximumNumberOfLines = 2
        statusLabel.isHidden = true
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        cancelButton.title = L("取消", "Cancel")
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        connectButton.title = L("连接", "Connect")
        connectButton.bezelStyle = .rounded
        connectButton.keyEquivalent = "\r"
        connectButton.target = self
        connectButton.action = #selector(connectClicked)
        connectButton.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(titleLabel)
        contentView.addSubview(addressField)
        contentView.addSubview(addFavoriteButton)
        contentView.addSubview(recentsButton)
        contentView.addSubview(favHeader)
        contentView.addSubview(favoritesScroll)
        contentView.addSubview(removeFavoriteButton)
        contentView.addSubview(hintLabel)
        contentView.addSubview(statusSpinner)
        contentView.addSubview(statusLabel)
        contentView.addSubview(cancelButton)
        contentView.addSubview(connectButton)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),

            addressField.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            addressField.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            addressField.trailingAnchor.constraint(equalTo: addFavoriteButton.leadingAnchor, constant: -8),

            addFavoriteButton.centerYAnchor.constraint(equalTo: addressField.centerYAnchor),
            addFavoriteButton.trailingAnchor.constraint(equalTo: recentsButton.leadingAnchor, constant: -6),
            addFavoriteButton.widthAnchor.constraint(equalToConstant: 28),

            recentsButton.centerYAnchor.constraint(equalTo: addressField.centerYAnchor),
            recentsButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            recentsButton.widthAnchor.constraint(equalToConstant: 28),

            favHeader.topAnchor.constraint(equalTo: addressField.bottomAnchor, constant: 14),
            favHeader.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),

            favoritesScroll.topAnchor.constraint(equalTo: favHeader.bottomAnchor, constant: 6),
            favoritesScroll.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            favoritesScroll.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            favoritesScroll.heightAnchor.constraint(equalToConstant: 142),

            removeFavoriteButton.topAnchor.constraint(equalTo: favoritesScroll.bottomAnchor, constant: 8),
            removeFavoriteButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            removeFavoriteButton.widthAnchor.constraint(equalToConstant: 28),

            hintLabel.centerYAnchor.constraint(equalTo: removeFavoriteButton.centerYAnchor),
            hintLabel.leadingAnchor.constraint(equalTo: removeFavoriteButton.trailingAnchor, constant: 10),
            hintLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),

            statusSpinner.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            statusSpinner.centerYAnchor.constraint(equalTo: connectButton.centerYAnchor),

            statusLabel.leadingAnchor.constraint(equalTo: statusSpinner.trailingAnchor, constant: 6),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: cancelButton.leadingAnchor, constant: -10),
            statusLabel.centerYAnchor.constraint(equalTo: connectButton.centerYAnchor),

            connectButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            connectButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
            connectButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 78),

            cancelButton.trailingAnchor.constraint(equalTo: connectButton.leadingAnchor, constant: -8),
            cancelButton.centerYAnchor.constraint(equalTo: connectButton.centerYAnchor),
            cancelButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 78)
        ])

        refreshLocalization()
    }

    private func refreshLocalization() {
        window?.title = L("连接服务器", "Connect to Server")
        if let contentView = window?.contentView {
            for subview in contentView.subviews {
                if subview.identifier?.rawValue == "ServerAddressLabel", let label = subview as? NSTextField {
                    label.stringValue = L("服务器地址：", "Server Address:")
                } else if subview.identifier?.rawValue == "FavoriteServersLabel", let label = subview as? NSTextField {
                    label.stringValue = L("常用服务器：", "Favorite Servers:")
                }
            }
        }
        hintLabel.stringValue = L(
            "支持 SMB、WebDAV (http/https)、NFS、AFP、只读 FTP",
            "Supports SMB, WebDAV (http/https), NFS, AFP, read-only FTP"
        )
        cancelButton.title = L("取消", "Cancel")
        connectButton.title = L("连接", "Connect")
    }

    private func reloadFavorites() {
        favorites = NetworkServerService.shared.favoriteServers
        favoritesTable.reloadData()
        updateButtons()
    }

    private func updateButtons() {
        let hasText = !addressField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        connectButton.isEnabled = hasText && !isConnecting
        addFavoriteButton.isEnabled = hasText && !isConnecting
        removeFavoriteButton.isEnabled = favoritesTable.selectedRow >= 0 && !isConnecting
        recentsButton.isEnabled = !isConnecting
        addressField.isEnabled = !isConnecting
    }

    private func setConnecting(_ connecting: Bool, statusMessage: String? = nil, isError: Bool = false) {
        isConnecting = connecting
        if connecting {
            statusSpinner.startAnimation(nil)
            statusLabel.textColor = .secondaryLabelColor
            statusLabel.stringValue = statusMessage ?? L("正在连接服务器…", "Connecting to server…")
            statusLabel.isHidden = false
        } else {
            statusSpinner.stopAnimation(nil)
            if let statusMessage, !statusMessage.isEmpty {
                statusLabel.textColor = isError ? .systemRed : .secondaryLabelColor
                statusLabel.stringValue = statusMessage
                statusLabel.isHidden = false
            } else {
                statusLabel.stringValue = ""
                statusLabel.isHidden = true
            }
        }
        updateButtons()
    }

    #if DEBUG
    func configureLayoutAudit(connecting: Bool, error: String? = nil) {
        addressField.stringValue = "smb://synthetic.invalid/a-very-long-shared-folder"
        favorites = ["smb://synthetic.invalid/a-very-long-shared-folder", "smb://example.invalid/fixture"]
        favoritesTable.reloadData()
        setConnecting(connecting, statusMessage: error, isError: error != nil)
    }
    #endif

    // MARK: - Actions

    @objc private func addFavoriteClicked() {
        let raw = addressField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        switch NetworkServerService.validateAndNormalize(raw) {
        case .success(let url):
            let display = NetworkServerService.canonicalDisplayString(url.absoluteString)
            NetworkServerService.shared.addFavorite(display)
            redactAddressField()
            addressField.stringValue = display
            reloadFavorites()
            if let idx = favorites.firstIndex(of: display) {
                favoritesTable.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
                favoritesTable.scrollRowToVisible(idx)
            }
            setConnecting(false, statusMessage: L("已添加到常用服务器", "Added to Favorite Servers"), isError: false)
        case .failure(let error):
            setConnecting(false, statusMessage: error.localizedDescription, isError: true)
        }
    }

    @objc private func removeFavoriteClicked() {
        let row = favoritesTable.selectedRow
        guard favorites.indices.contains(row) else { return }
        NetworkServerService.shared.removeFavorite(favorites[row])
        reloadFavorites()
    }

    @objc private func showRecentsMenu(_ sender: NSButton) {
        let recents = NetworkServerService.shared.recentServers
        let menu = NSMenu()
        if recents.isEmpty {
            let empty = NSMenuItem(title: L("暂无最近连接的服务器", "No Recent Servers"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for addr in recents {
                let item = NSMenuItem(title: addr, action: #selector(selectRecentServer(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = addr
                menu.addItem(item)
            }
            menu.addItem(.separator())
            let clear = NSMenuItem(title: L("清除最近使用的服务器", "Clear Recent Servers"), action: #selector(clearRecentServers), keyEquivalent: "")
            clear.target = self
            menu.addItem(clear)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc private func selectRecentServer(_ sender: NSMenuItem) {
        guard let addr = sender.representedObject as? String else { return }
        addressField.stringValue = addr
        updateButtons()
    }

    @objc private func clearRecentServers() {
        NetworkServerService.shared.clearRecents()
    }

    @objc private func favoritesDoubleClicked() {
        let row = favoritesTable.clickedRow
        guard !isConnecting, favorites.indices.contains(row) else { return }
        addressField.stringValue = favorites[row]
        updateButtons()
        connectClicked()
    }

    @objc private func cancelClicked() {
        if isConnecting {
            requestGeneration &+= 1
            NetworkServerService.shared.cancelActiveMount()
            redactAddressField()
            setConnecting(false, statusMessage: L("已取消连接", "Connection cancelled"), isError: false)
        } else {
            window?.close()
        }
    }

    @objc private func connectClicked() {
        let raw = addressField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !isConnecting else { return }

        requestGeneration &+= 1
        let request = requestGeneration
        // Capture the original URL only for this request, then remove userinfo from the
        // long-lived field editor before handing it off to native authentication.
        setConnecting(true, statusMessage: L("正在连接…", "Connecting…"))
        redactAddressField()
        NetworkServerService.shared.mount(rawAddress: raw) { [weak self] result in
            guard let self, self.requestGeneration == request, self.isConnecting else { return }
            switch result {
            case .mounted(let urls):
                let open = self.onMounted
                self.setConnecting(false)
                self.window?.close()
                if let first = urls.first { open?(first) }
            case .cancelled:
                self.setConnecting(false, statusMessage: L("已取消连接", "Connection cancelled"), isError: false)
            case .failed(let message):
                self.setConnecting(false, statusMessage: message, isError: true)
            }
        }
    }

    private func redactAddressField() {
        let raw = addressField.stringValue
        let sanitized = NetworkServerService.canonicalDisplayString(raw)
        if let window, addressField.currentEditor() != nil {
            window.endEditing(for: addressField)
        }
        // Let the user correct a malformed address or unsupported scheme. Only retain
        // that raw draft if it has no possible userinfo/query/fragment delimiters.
        // Persisted recents/favorites still always go through strict canonicalization.
        let lower = raw.lowercased()
        let potentiallySensitive = ["@", "?", "#", "%40", "%3f", "%23"].contains { lower.contains($0) }
        addressField.stringValue = sanitized.isEmpty && !potentiallySensitive ? raw : sanitized
    }

    // MARK: - NSWindowDelegate & NSTextFieldDelegate

    func windowWillClose(_ notification: Notification) {
        requestGeneration &+= 1
        if isConnecting {
            NetworkServerService.shared.cancelActiveMount()
            setConnecting(false)
        }
        redactAddressField()
        onMounted = nil
    }

    func controlTextDidChange(_ obj: Notification) {
        if !statusLabel.isHidden && !isConnecting {
            statusLabel.isHidden = true
        }
        updateButtons()
    }

    // MARK: - NSTableViewDataSource & NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        favorites.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard favorites.indices.contains(row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("FavoriteServerCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = id
            let iv = NSImageView()
            iv.image = NSImage(systemSymbolName: "externaldrive.connected.to.line.below", accessibilityDescription: nil)
            iv.contentTintColor = .controlAccentColor
            iv.translatesAutoresizingMaskIntoConstraints = false
            let tf = NSTextField(labelWithString: "")
            tf.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body)
            tf.lineBreakMode = .byTruncatingMiddle
            tf.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(iv)
            v.addSubview(tf)
            v.imageView = iv
            v.textField = tf
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 6),
                iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 16),
                iv.heightAnchor.constraint(equalToConstant: 16),
                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -6),
                tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
            ])
            return v
        }()
        cell.textField?.stringValue = favorites[row]
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = favoritesTable.selectedRow
        if !isConnecting, favorites.indices.contains(row) {
            addressField.stringValue = favorites[row]
        }
        updateButtons()
    }
}
