import AppKit
import Foundation

/// FinderX Presence（设备临场感知 V1）面板，挂载于主界面「Finder X → 临场感知」标签页内。
@MainActor
final class PresenceSettingsView: NSView {
    private let scrollView = GlassScrollView()
    private let documentView = FlippedDocumentView()
    private let stack = NSStackView()
    private let embedded: Bool
    private let usesLiveState: Bool

    // Master & Status
    private let enabledSwitch = NSSwitch()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let permissionBtn = NSButton()
    private let testLockBtn = NSButton()

    // Trusted & Discovered Devices
    private let trustedStack = NSStackView()
    private let scanToggleBtn = NSButton()
    private let scanHintLabel = NSTextField(wrappingLabelWithString: "")
    private let discoveredStack = NSStackView()
    private let anonymousSummary = NSTextField(wrappingLabelWithString: "")
    private let systemNamesLabel = NSTextField(wrappingLabelWithString: "")
    private let systemNamesHeader = NSTextField(wrappingLabelWithString: "")
    private let systemBluetoothBtn = NSButton()
    private var isDiscoveryOpen = false
    private let discoveryOwner = UUID()
    private var presentationActive = false
    private var trustedRows: [String: DeviceRow] = [:]
    private var discoveredRows: [String: DeviceRow] = [:]
    private var trustedEmpty: NSTextField?
    private var discoveredEmpty: NSTextField?

    /// Controls carry the device identity captured at render time, never a sort index.
    private final class DeviceButton: NSButton { var deviceID = "" }
    @MainActor private final class DeviceRow {
        let icon = NSImageView()
        let name = NSTextField(labelWithString: "")
        let meta = NSTextField(labelWithString: "")
        let button = DeviceButton()
        let row: NSStackView
        init(id: String, trusted: Bool, target: AnyObject, action: Selector) {
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 14).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 14).isActive = true
            name.font = .systemFont(ofSize: 12, weight: trusted ? .medium : .regular)
            name.lineBreakMode = .byTruncatingTail
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            meta.font = .monospacedDigitSystemFont(ofSize: 11, weight: trusted ? .regular : .medium)
            button.deviceID = id
            button.target = target
            button.action = action
            button.bezelStyle = trusted ? .inline : .rounded
            button.controlSize = trusted ? .small : .mini
            row = NSStackView(views: trusted ? [icon, name, meta, NSView(), button] : [icon, name, NSView(), meta, button])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
        }
    }

    // Policies
    private let lockOnAwaySwitch = NSSwitch()
    private let manualLockGuardSwitch = NSSwitch()
    private let wakeOnApproachSwitch = NSSwitch()
    private let pauseMediaSwitch = NSSwitch()

    // Only meaningful product choices; radio tuning is algorithm-owned.
    private let matchModePopup = NSPopUpButton()
    private let protectionPopup = NSPopUpButton()

    override var isHidden: Bool {
        didSet {
            if isHidden { stopOwnedDiscovery() }
            else if presentationActive { syncFromSettings() }
        }
    }

    convenience init(embedded: Bool = false) {
        self.init(embedded: embedded, usesLiveState: true)
    }

    private init(embedded: Bool, usesLiveState: Bool) {
        self.embedded = embedded
        self.usesLiveState = usesLiveState
        super.init(frame: .zero)
        setupUI()
        guard usesLiveState else { return }
        syncFromSettings()
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshLiveState), name: BluetoothPresenceService.statusDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(relevantSettingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshLiveState), name: NSApplication.didBecomeActiveNotification, object: nil
        )
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if usesLiveState {
            let owner = discoveryOwner
            Task { @MainActor in BluetoothPresenceService.shared.endDiscoverySession(owner: owner) }
        }
    }

    func setPresentationActive(_ active: Bool) {
        guard presentationActive != active else { return }
        presentationActive = active
        if active { syncFromSettings() }
        else { stopOwnedDiscovery() }
    }

    private func stopOwnedDiscovery() {
        guard isDiscoveryOpen else { return }
        isDiscoveryOpen = false
        BluetoothPresenceService.shared.endDiscoverySession(owner: discoveryOwner)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopOwnedDiscovery() }
        else if presentationActive { syncFromSettings() }
    }

    @objc private func relevantSettingsDidChange(_ note: Notification) {
        guard presentationActive, note.affectsSettingsDomain(.presence, .language) else { return }
        syncFromSettings()
    }

    private func setupUI() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = embedded ? NSEdgeInsetsZero : NSEdgeInsets(top: 4, left: 0, bottom: 20, right: 4)
        stack.translatesAutoresizingMaskIntoConstraints = false
        if embedded {
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: topAnchor),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
        } else {
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = false
            scrollView.autohidesScrollers = true
            scrollView.drawsBackground = false
            scrollView.borderType = .noBorder
            scrollView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(scrollView)
            documentView.translatesAutoresizingMaskIntoConstraints = false
            scrollView.documentView = documentView
            documentView.addSubview(stack)
            NSLayoutConstraint.activate([
                scrollView.topAnchor.constraint(equalTo: topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
                scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
                documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
                stack.topAnchor.constraint(equalTo: documentView.topAnchor),
                stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor)
            ])
        }

        // 1. Master switch + live status
        enabledSwitch.target = self
        enabledSwitch.action = #selector(enabledChanged)

        testLockBtn.title = L("测试锁屏", "Test Lock")
        testLockBtn.bezelStyle = .rounded
        testLockBtn.controlSize = .small
        testLockBtn.target = self
        testLockBtn.action = #selector(testLockClicked)

        let masterControls = NSStackView(views: [testLockBtn, enabledSwitch])
        masterControls.orientation = .horizontal
        masterControls.alignment = .centerY
        masterControls.spacing = 10

        statusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        statusLabel.textColor = .secondaryLabelColor
        SettingsUI.configureWrappingLabel(statusLabel)

        permissionBtn.title = L("前往蓝牙设置…", "Open Bluetooth Settings…")
        permissionBtn.bezelStyle = .rounded
        permissionBtn.controlSize = .small
        permissionBtn.target = self
        permissionBtn.action = #selector(openBluetoothSettingsClicked)

        let masterRow = SettingsUI.makeRow(
            title: L("启用蓝牙设备临场感知", "Enable Bluetooth Presence Awareness"),
            subtitle: L("通过被动扫描可信设备（iPhone、Apple Watch 等）BLE 信号实现离开自动锁屏与临场联动；不保存系统密码，不依赖辅助功能。", "Passively tracks trusted BLE devices (iPhone, Apple Watch) for walk-away auto-lock and presence events. Never stores passwords or requires Accessibility."),
            control: masterControls, searchAliases: "Bluetooth BLE 蓝牙 iPhone Apple Watch 临场感知"
        )
        let masterGroup = NSStackView(views: [masterRow, statusLabel, permissionBtn])
        masterGroup.orientation = .vertical
        masterGroup.alignment = .leading
        masterGroup.spacing = 6
        masterGroup.detachesHiddenViews = true
        masterRow.widthAnchor.constraint(equalTo: masterGroup.widthAnchor).isActive = true
        statusLabel.widthAnchor.constraint(lessThanOrEqualTo: masterGroup.widthAnchor).isActive = true

        // 2. Trusted devices + nearby scanner
        scanToggleBtn.title = L("扫描附近设备", "Scan Nearby Devices")
        scanToggleBtn.bezelStyle = .rounded
        scanToggleBtn.controlSize = .small
        scanToggleBtn.target = self
        scanToggleBtn.action = #selector(toggleScanClicked)

        let devicesHeader = SettingsUI.makeRow(
            title: L("已绑定可信设备", "Trusted Devices"),
            subtitle: L("仅绑定能确认名称的 BLE 设备；名称不代表所有权。系统蓝牙标识变化后可能需要重新绑定。", "Bind only BLE devices whose names you recognize. Names do not prove ownership; rebinding may be needed after a system identifier changes."),
            control: scanToggleBtn
        )

        trustedStack.orientation = .vertical
        trustedStack.alignment = .leading
        trustedStack.spacing = 6

        scanHintLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        scanHintLabel.textColor = .secondaryLabelColor
        scanHintLabel.isHidden = true

        discoveredStack.orientation = .vertical
        discoveredStack.alignment = .leading
        discoveredStack.spacing = 6
        discoveredStack.isHidden = true

        for label in [anonymousSummary, systemNamesHeader, systemNamesLabel] {
            label.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            label.textColor = .secondaryLabelColor
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.isHidden = true
        }
        systemNamesHeader.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        systemNamesHeader.stringValue = L("系统已配对设备（仅供名称核对，不代表正在附近）", "System-paired devices (name reference only, not necessarily nearby)")
        systemBluetoothBtn.title = L("打开系统蓝牙设置核对设备…", "Check Devices in Bluetooth Settings…")
        systemBluetoothBtn.bezelStyle = .rounded
        systemBluetoothBtn.controlSize = .small
        systemBluetoothBtn.target = self
        systemBluetoothBtn.action = #selector(openBluetoothSettingsClicked)
        systemBluetoothBtn.isHidden = true

        let devicesGroup = NSStackView(views: [devicesHeader, trustedStack, scanHintLabel, discoveredStack,
                                             anonymousSummary, systemNamesHeader, systemNamesLabel, systemBluetoothBtn])
        devicesGroup.orientation = .vertical
        devicesGroup.alignment = .leading
        devicesGroup.spacing = 8
        devicesGroup.detachesHiddenViews = true
        devicesHeader.widthAnchor.constraint(equalTo: devicesGroup.widthAnchor).isActive = true
        trustedStack.widthAnchor.constraint(equalTo: devicesGroup.widthAnchor).isActive = true
        discoveredStack.widthAnchor.constraint(equalTo: devicesGroup.widthAnchor).isActive = true
        for label in [scanHintLabel, anonymousSummary, systemNamesHeader, systemNamesLabel] {
            label.widthAnchor.constraint(lessThanOrEqualTo: devicesGroup.widthAnchor).isActive = true
        }

        // 3. Behavior policies
        lockOnAwaySwitch.target = self
        lockOnAwaySwitch.action = #selector(lockOnAwayChanged)

        manualLockGuardSwitch.target = self
        manualLockGuardSwitch.action = #selector(manualLockGuardChanged)

        wakeOnApproachSwitch.target = self
        wakeOnApproachSwitch.action = #selector(wakeOnApproachChanged)

        pauseMediaSwitch.target = self
        pauseMediaSwitch.action = #selector(pauseMediaChanged)

        // 4. Device rule and one departure-protection duration
        for mode in PresenceDeviceMatchMode.allCases {
            matchModePopup.addItem(withTitle: mode.title)
        }
        matchModePopup.target = self
        matchModePopup.action = #selector(matchModeChanged)

        for seconds in AppSettings.availablePresenceDepartureProtectionSeconds {
            let title: String
            switch seconds {
            case PresenceDepartureProtection.recommendedSeconds: title = L("\(seconds) 秒（推荐）", "\(seconds)s (Recommended)")
            default: title = L("\(seconds) 秒", "\(seconds)s")
            }
            protectionPopup.addItem(withTitle: title)
            protectionPopup.lastItem?.tag = seconds
        }
        protectionPopup.target = self
        protectionPopup.action = #selector(protectionChanged)

        let card = SettingsUI.makeCard(rows: [
            masterGroup,
            devicesGroup,
            SettingsUI.makeRow(
                title: L("多设备判定", "Multi-Device Rule"),
                subtitle: L("仅本次会话确认在场的设备参与。任一设备：全部离开才锁屏；全部设备：任一确认离开即可锁屏。未携带的设备不阻塞布防。", "Only devices confirmed nearby this session participate. Any Device: lock when all leave. All Devices: lock when any leaves. Devices left behind do not block arming."),
                control: matchModePopup
            ),
            SettingsUI.makeRow(
                title: L("离开自动锁屏", "Auto-Lock on Walk-Away"),
                subtitle: L("确认离开且 Mac 闲置才锁屏；操作取消本次离开。解锁后重新确认在场设备，避免反复锁屏。", "Lock after confirmed departure and Mac inactivity. Activity cancels that episode. After unlocking, re-confirm nearby devices to prevent repeated locks."),
                control: lockOnAwaySwitch
            ),
            SettingsUI.makeRow(
                title: L("离开保护时间", "Departure Protection"),
                subtitle: L("确认离开后按此时间锁屏；严格双设备同时失联可联合确认，单设备失联仍延长保护。期间任何输入均取消。", "Lock after this confirmation delay. In All Devices mode two independent signal gaps may corroborate departure; single-device loss keeps extended protection. Input cancels."),
                control: protectionPopup,
                searchAliases: L("离开延迟 无信号超时 自动锁屏等待 RSSI 阈值", "away delay signal loss timeout auto lock RSSI threshold")
            ),
            SettingsUI.makeRow(
                title: L("手动锁屏保护", "Manual Lock Guard"),
                subtitle: L("手动锁屏后，须经历一次“离开 → 返回”周期才响应自动唤醒，避免刚锁屏就误亮屏", "After a manual lock, suppresses auto-wake until you walk away and return"),
                control: manualLockGuardSwitch
            ),
            SettingsUI.makeRow(
                title: L("靠近唤醒屏幕（实验性）", "Wake Display on Approach (Experimental)"),
                subtitle: L("仅在息屏且系统未进入深度休眠时生效；保留 Apple Watch / Touch ID 原生认证，不自动输入密码", "Works only from display sleep while the Mac is awake; keeps native Apple Watch / Touch ID authentication"),
                control: wakeOnApproachSwitch
            ),
            SettingsUI.makeRow(
                title: L("离开自动锁屏时暂停音乐", "Pause Music on Auto-Lock"),
                subtitle: L("仅在 Apple Music 或 Spotify 正在运行时暂停播放", "Pauses playback only when Apple Music or Spotify is already running"),
                control: pauseMediaSwitch
            )
        ])
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - Sync

    @objc func syncFromSettings() {
        guard usesLiveState else { return }
        let s = AppSettings.shared
        enabledSwitch.state = s.presenceEnabled ? .on : .off
        lockOnAwaySwitch.state = s.presenceLockOnAwayEnabled ? .on : .off
        manualLockGuardSwitch.state = s.presenceManualLockGuardEnabled ? .on : .off
        wakeOnApproachSwitch.state = s.presenceWakeOnApproachEnabled ? .on : .off
        pauseMediaSwitch.state = s.presencePauseMediaOnAway ? .on : .off

        if let idx = PresenceDeviceMatchMode.allCases.firstIndex(of: s.presenceMatchMode) {
            matchModePopup.selectItem(at: idx)
        }

        protectionPopup.selectItem(withTag: Int(s.presenceDepartureProtectionSeconds))
        protectionPopup.isEnabled = s.presenceLockOnAwayEnabled

        refreshLiveState()
    }

    @objc private func refreshLiveState() {
        guard usesLiveState, presentationActive, !isHiddenOrHasHiddenAncestor else { return }
        renderLiveState(BluetoothPresenceService.shared.liveSnapshot,
                        trusted: AppSettings.shared.presenceTrustedDevices,
                        bluetoothPermissionGranted: PermissionManager.isGranted(.bluetooth))
    }

    #if DEBUG
    /// Render the same settings rows without connecting to the BLE service or
    /// reading/writing trusted device preferences. Never order this fixture front.
    static func layoutFixture() -> PresenceSettingsView {
        PresenceSettingsView(embedded: false, usesLiveState: false)
    }
    func renderLayoutFixture(_ snap: PresenceRuntimeSnapshot, trusted: [PresenceTrustedDevice]) {
        renderLiveState(snap, trusted: trusted, bluetoothPermissionGranted: snap.isBluetoothAuthorized)
    }
    var layoutFixtureStatus: NSTextField { statusLabel }
    var layoutFixturePermissionButton: NSButton { permissionBtn }
    var layoutFixtureDeviceLabels: [NSTextField] { trustedRows.values.map(\.meta) }
    #endif

    private func renderLiveState(_ snap: PresenceRuntimeSnapshot, trusted: [PresenceTrustedDevice],
                                 bluetoothPermissionGranted: @autoclosure () -> Bool) {
        enabledSwitch.state = snap.isEnabled ? .on : .off

        permissionBtn.isHidden = true
        if !snap.isEnabled && !isDiscoveryOpen {
            statusLabel.stringValue = L("当前已关闭（零蓝牙扫描与后台耗电）", "Off (zero BLE scanning and zero background overhead)")
            statusLabel.textColor = .secondaryLabelColor
        } else if !snap.isBluetoothAuthorized && snap.bluetoothStateDescription.contains("权限") || (!snap.isBluetoothAuthorized && !bluetoothPermissionGranted() && snap.isScanning == false && snap.bluetoothStateDescription.lowercased().contains("permission")) {
            statusLabel.stringValue = L("需要蓝牙权限才能扫描附近设备。", "Bluetooth permission is required to scan nearby devices.")
            statusLabel.textColor = .systemOrange
            permissionBtn.isHidden = false
        } else if !snap.isBluetoothPoweredOn {
            statusLabel.stringValue = snap.bluetoothStateDescription
            statusLabel.textColor = .systemOrange
        } else if trusted.isEmpty {
            statusLabel.stringValue = L("蓝牙已就绪 · 请点击「扫描附近设备」绑定至少一台可信设备", "Bluetooth ready · Click “Scan Nearby Devices” to bind a trusted device")
            statusLabel.textColor = .secondaryLabelColor
        } else {
            let guardTag = snap.isManualLockGuarded ? L(" · 手动锁屏保护中", " · Manual Lock Guard") : ""
            let session = snap.lockSession
            let scopeCount = session?.monitoredDeviceIDs.count ?? 0
            let scopeTag = session != nil && scopeCount > 0
                ? L(" · 本次已布防 \(scopeCount)/\(trusted.count)", " · \(scopeCount)/\(trusted.count) armed this session") : ""
            let displayState = session?.state ?? snap.overallState
            if snap.lockStatus == .notArmed || (snap.lockStatus == .activityVeto && scopeCount == 0) {
                // A device's physical "away" label is not a pending lock.
                // No session baseline means no auto-lock authorization.
                statusLabel.stringValue = snap.lockStatus.title + guardTag
                statusLabel.textColor = .secondaryLabelColor
            } else if snap.lockStatus == .screenLocked {
                statusLabel.stringValue = snap.lockStatus.title + guardTag
                statusLabel.textColor = .secondaryLabelColor
            } else if snap.lockStatus == .deviceConflict {
                statusLabel.stringValue = L("设备信号不一致", "Device signals disagree") + guardTag + " · " + snap.lockStatus.title + scopeTag
                statusLabel.textColor = .secondaryLabelColor
            } else if snap.lockStatus == .present, session != nil {
                statusLabel.stringValue = snap.lockStatus.title + scopeTag +
                    (scopeCount < trusted.count ? L(" · 其余设备暂不参与", " · Other devices not yet participating") : "") + guardTag
                statusLabel.textColor = .systemGreen
            } else {
                let eventTag: String
                if snap.lockStatus != .present && snap.lockStatus != .disabled {
                    eventTag = " · \(snap.lockStatus.title)"
                } else {
                    eventTag = snap.lastEventSummary.map { " · \($0)" } ?? ""
                }
                var progressTag = ""
                if [.confirming,.extendedProtection,.activeUser].contains(snap.lockStatus),
                   let progress = session?.progress {
                    var remaining: [String] = []
                    if progress.confirmationRemaining > 0 {
                        let seconds = progress.confirmationRemaining
                        remaining.append(L("确认剩余 \(seconds)s", "Confirming: \(seconds)s"))
                    }
                    if let seconds = progress.idleRemaining, seconds > 0 {
                        remaining.append(L("仍需闲置 \(seconds)s", "Idle needed: \(seconds)s"))
                    }
                    if !remaining.isEmpty { progressTag = " · " + remaining.joined(separator: " · ") }
                }
                statusLabel.stringValue = "\(displayState.title)\(guardTag)\(eventTag)\(progressTag)\(scopeTag)"
                switch displayState {
                case .near: statusLabel.textColor = .systemGreen
                case .away: statusLabel.textColor = .systemOrange
                case .unknown: statusLabel.textColor = .secondaryLabelColor
                }
            }
        }

        scanToggleBtn.title = isDiscoveryOpen ? L("停止扫描", "Stop Scanning") : L("扫描附近设备", "Scan Nearby Devices")
        scanHintLabel.isHidden = !isDiscoveryOpen
        discoveredStack.isHidden = !isDiscoveryOpen
        anonymousSummary.isHidden = !isDiscoveryOpen || !snap.isBluetoothPoweredOn
        systemNamesHeader.isHidden = !isDiscoveryOpen || !snap.isBluetoothPoweredOn
        systemNamesLabel.isHidden = systemNamesHeader.isHidden
        systemBluetoothBtn.isHidden = !isDiscoveryOpen
        if isDiscoveryOpen {
            scanHintLabel.stringValue = snap.isBluetoothPoweredOn
                ? L("正在扫描可识别名称的 BLE 设备。优先使用系统返回的 BLE 名称，其次使用广播名称；请核对名称后绑定。", "Scanning BLE devices with recognizable names. System-provided BLE names take precedence over advertised names; confirm yours before binding.")
                : snap.bluetoothStateDescription
            anonymousSummary.stringValue = L(
                "未公开名称的广播：\(snap.anonymousObservationCount) 条标识（不等于实际设备数）。无法判断属于谁，不允许绑定。Apple 设备可能出于隐私原因隐藏名称；若设备没有出现，请尝试让它进入可发现状态并重新扫描。",
                "Unnamed broadcasts: \(snap.anonymousObservationCount) identifiers (not a physical device count). Ownership cannot be determined; binding is unavailable. Apple devices may hide their names for privacy. Try making your device discoverable and rescan."
            )
            let systemEntries = snap.systemPairedDevices
            let names = systemEntries.prefix(16).map {
                "• \($0.name) · " + ($0.isConnected ? L("已连接", "Connected") : L("未连接", "Not connected"))
            }.joined(separator: "\n")
            let truncation = systemEntries.count > 16
                ? L("\n另有 \(systemEntries.count - 16) 台，请在系统蓝牙设置查看。", "\n\(systemEntries.count - 16) more; see Bluetooth Settings.")
                : ""
            let referenceHint = L("系统名称只供核对，不能凭同名或信号强弱自动关联到 BLE 标识。", "System names are a reference only. A matching name or signal strength cannot identify a BLE peer.")
            systemNamesLabel.stringValue = (names.isEmpty ? L("系统暂无可读取的配对设备名称。", "No paired-device names available from the system.") : names + truncation) + "\n" + referenceHint
        }

        rebuildTrustedDevices(snap: snap, trusted: trusted)
        if isDiscoveryOpen {
            rebuildDiscoveredDevices(snap: snap)
        }
    }

    private func rebuildTrustedDevices(snap: PresenceRuntimeSnapshot, trusted: [PresenceTrustedDevice]) {
        let ids = trusted.map { $0.id.uuidString }
        let desired = Set(ids)
        for key in Array(trustedRows.keys) where !desired.contains(key) {
            if let row = trustedRows.removeValue(forKey: key)?.row { trustedStack.removeArrangedSubview(row); row.removeFromSuperview() }
        }
        if trusted.isEmpty {
            if trustedEmpty == nil {
                let empty = NSTextField(labelWithString: "")
                empty.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
                empty.textColor = .tertiaryLabelColor
                trustedStack.addArrangedSubview(empty)
                trustedEmpty = empty
            }
            trustedEmpty?.stringValue = L("尚未绑定可信设备", "No trusted devices bound yet")
            return
        }
        if let empty = trustedEmpty { trustedStack.removeArrangedSubview(empty); empty.removeFromSuperview(); trustedEmpty = nil }
        let telemetryByID = Dictionary(uniqueKeysWithValues: snap.trustedTelemetry.map { ($0.device.id, $0) })
        for (idx, device) in trusted.enumerated() {
            let key = ids[idx]
            let item: DeviceRow
            if let existing = trustedRows[key] { item = existing }
            else {
                item = DeviceRow(id: key, trusted: true, target: self, action: #selector(removeTrustedClicked(_:)))
                trustedRows[key] = item
                trustedStack.addArrangedSubview(item.row)
                item.row.widthAnchor.constraint(equalTo: trustedStack.widthAnchor).isActive = true
            }
            let t = telemetryByID[device.id]
            let symbol = device.isAppleDevice ? "iphone.radiowaves.left.and.right" : "dot.radiowaves.left.and.right"
            item.icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            switch t?.state ?? .unknown {
            case .near: item.icon.contentTintColor = .systemGreen
            case .away: item.icon.contentTintColor = .systemOrange
            case .unknown: item.icon.contentTintColor = .secondaryLabelColor
            }
            let rssiText: String
            if let t, t.evidence == .signalGap || t.evidence == .lossConfirmed {
                let age = Int(t.ageSeconds ?? 0)
                rssiText = t.evidence == .lossConfirmed
                    ? L("长时间无信号 · \(age)s", "Long signal loss · \(age)s")
                    : L("信号暂失 · \(age)s · 待确认", "Signal gap · \(age)s · Uncertain")
            } else if let t, let smoothed = t.smoothedRSSI {
                let phase = t.evidence == .weakPending ? L("弱信号确认中", "Confirming weak signal") : t.state.title
                rssiText = "\(Int(round(smoothed))) dBm · \(phase)"
            } else { rssiText = snap.isEnabled ? L("等待信号…", "Waiting…") : L("已暂停", "Paused") }
            let trustedName = PresenceDiscoveryIdentity.readableName(device.name) ?? L("原绑定 · 名称未核实", "Existing binding · name unverified")
            if item.name.stringValue != trustedName { item.name.stringValue = trustedName }
            item.name.toolTip = trustedName
            if item.meta.stringValue != rssiText { item.meta.stringValue = rssiText }
            item.meta.textColor = .secondaryLabelColor
            item.meta.toolTip = snap.lockSession.map { session in
                session.monitoredDeviceIDs.contains(device.id)
                    ? L("本次会话已布防；离开按多设备规则判断。", "Armed this session; departure follows the multi-device rule.")
                    : L("本次会话尚未确认在场，不会因该设备原本远离而锁屏。", "Not yet confirmed nearby this session; its existing absence cannot trigger a lock.")
            }
            item.button.title = L("移除", "Remove")
            moveRow(item.row, to: idx, in: trustedStack)
        }
    }

    private func rebuildDiscoveredDevices(snap: PresenceRuntimeSnapshot) {
        let items = snap.discoveredDevices
        let desired = Set(items.map(\.peripheralUUID))
        for key in Array(discoveredRows.keys) where !desired.contains(key) {
            if let row = discoveredRows.removeValue(forKey: key)?.row { discoveredStack.removeArrangedSubview(row); row.removeFromSuperview() }
        }
        if items.isEmpty {
            if discoveredEmpty == nil {
                let empty = NSTextField(labelWithString: "")
                empty.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
                empty.textColor = .tertiaryLabelColor
                discoveredStack.addArrangedSubview(empty)
                discoveredEmpty = empty
            }
            discoveredEmpty?.stringValue = L("暂未发现可识别名称的 BLE 设备…", "No nearby BLE devices with recognizable names yet…")
            return
        }
        if let empty = discoveredEmpty { discoveredStack.removeArrangedSubview(empty); empty.removeFromSuperview(); discoveredEmpty = nil }
        for (idx, device) in items.enumerated() {
            let key = device.peripheralUUID
            let item: DeviceRow
            if let existing = discoveredRows[key] { item = existing }
            else {
                item = DeviceRow(id: key, trusted: false, target: self, action: #selector(addDiscoveredClicked(_:)))
                discoveredRows[key] = item
                discoveredStack.addArrangedSubview(item.row)
                item.row.widthAnchor.constraint(equalTo: discoveredStack.widthAnchor).isActive = true
            }
            item.icon.image = NSImage(systemSymbolName: "antenna.radiowaves.left.and.right", accessibilityDescription: nil)
            item.icon.contentTintColor = .secondaryLabelColor
            if item.name.stringValue != device.name { item.name.stringValue = device.name }
            item.name.toolTip = device.name
            let text = "\(device.nameSource.title) · \(device.rssi) dBm"
            if item.meta.stringValue != text { item.meta.stringValue = text }
            item.meta.textColor = .secondaryLabelColor
            item.button.title = device.isTrusted ? L("已绑定", "Trusted") :
                device.isNameAmbiguous ? L("重名", "Duplicate") : L("添加", "Trust")
            item.button.isEnabled = device.canBind
            item.button.toolTip = device.isNameAmbiguous
                ? L("发现同名设备，无法可靠区分。请先修改设备名称后重新扫描。", "Multiple peers have the same name. Rename your device and rescan.")
                : L("仅绑定已经核实属于您的设备。", "Only bind a device you have identified as your own.")
            moveRow(item.row, to: idx, in: discoveredStack)
        }
    }

    private func moveRow(_ row: NSView, to index: Int, in stack: NSStackView) {
        guard let old = stack.arrangedSubviews.firstIndex(where: { $0 === row }), old != index else { return }
        stack.removeArrangedSubview(row)
        stack.insertArrangedSubview(row, at: index)
    }

    // MARK: - Actions

    @objc private func enabledChanged() {
        let on = (enabledSwitch.state == .on)
        AppSettings.shared.presenceEnabled = on
        BluetoothPresenceService.shared.syncRunningState()
        refreshLiveState()
    }

    @objc private func openBluetoothSettingsClicked() {
        PermissionManager.openSettings(for: .bluetooth)
    }

    @objc private func testLockClicked() {
        BluetoothPresenceService.shared.testLockScreenNow()
    }

    @objc private func toggleScanClicked() {
        isDiscoveryOpen.toggle()
        if isDiscoveryOpen {
            BluetoothPresenceService.shared.beginDiscoverySession(owner: discoveryOwner)
        } else {
            BluetoothPresenceService.shared.endDiscoverySession(owner: discoveryOwner)
        }
        refreshLiveState()
    }

    @objc private func addDiscoveredClicked(_ sender: NSButton) {
        guard let button = sender as? DeviceButton, let window,
              isDiscoveryOpen, presentationActive,
              let device = presenceDiscoveredDevice(withID: button.deviceID, in: BluetoothPresenceService.shared.liveSnapshot.discoveredDevices),
              device.canBind else { return }

        let alert = NSAlert()
        alert.messageText = L("确认绑定「\(device.name)」？", "Trust “\(device.name)”?")
        alert.informativeText = L(
            "名称来自\(device.nameSource.title)，不证明设备属于您。请核对实际设备；绑定后它将参与离开自动锁屏等临场策略。系统标识变化后可能需要重新绑定。",
            "This name comes from the \(device.nameSource.title.lowercased()) and does not prove ownership. Confirm your actual device; it will contribute to presence policies such as auto-lock. Rebinding may be needed if its system identifier changes."
        )
        alert.addButton(withTitle: L("确认绑定", "Confirm Binding"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn, self.isDiscoveryOpen, self.presentationActive else { return }
            let bound = BluetoothPresenceService.shared.addTrustedDevice(from: device)
            self.refreshLiveState()
            if bound == nil, let window = self.window {
                let warning = NSAlert()
                warning.messageText = L("设备已变化", "Device Changed")
                warning.informativeText = L("设备已消失、名称变化或出现重名，请重新扫描确认后再绑定。", "The peer disappeared, its name changed, or a duplicate appeared. Rescan before binding.")
                warning.addButton(withTitle: L("确定", "OK"))
                warning.beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }

    @objc private func removeTrustedClicked(_ sender: NSButton) {
        guard let button = sender as? DeviceButton, let id = UUID(uuidString: button.deviceID),
              AppSettings.shared.presenceTrustedDevices.contains(where: { $0.id == id }) else { return }
        BluetoothPresenceService.shared.removeTrustedDevice(id: id)
        refreshLiveState()
    }

    @objc private func lockOnAwayChanged() {
        AppSettings.shared.presenceLockOnAwayEnabled = (lockOnAwaySwitch.state == .on)
    }

    @objc private func manualLockGuardChanged() {
        AppSettings.shared.presenceManualLockGuardEnabled = (manualLockGuardSwitch.state == .on)
    }

    @objc private func wakeOnApproachChanged() {
        AppSettings.shared.presenceWakeOnApproachEnabled = (wakeOnApproachSwitch.state == .on)
    }

    @objc private func pauseMediaChanged() {
        AppSettings.shared.presencePauseMediaOnAway = (pauseMediaSwitch.state == .on)
    }

    @objc private func matchModeChanged() {
        let idx = matchModePopup.indexOfSelectedItem
        guard PresenceDeviceMatchMode.allCases.indices.contains(idx) else { return }
        AppSettings.shared.presenceMatchMode = PresenceDeviceMatchMode.allCases[idx]
    }

    @objc private func protectionChanged() {
        guard let seconds = protectionPopup.selectedItem?.tag,
              AppSettings.availablePresenceDepartureProtectionSeconds.contains(seconds) else { return }
        AppSettings.shared.presenceDepartureProtectionSeconds = TimeInterval(seconds)
    }
}
