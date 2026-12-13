import AppKit

final class ArchiveOptionsView: NSStackView {
    private let action: ArchiveAction
    private let formatPicker = NSPopUpButton()
    private let levelPicker = NSPopUpButton()
    private var checkboxes: [ArchiveFlag: NSButton] = [:]

    var onChange: ((ArchiveSettings) -> Void)?
    var settings: ArchiveSettings {
        didSet { syncControls() }
    }

    init(action: ArchiveAction, settings: ArchiveSettings, isPreferences: Bool = false) {
        self.action = action
        self.settings = settings
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 8

        if action == .compress {
            formatPicker.addItems(withTitles: ArchiveFormat.allCases.map(\.title))
            levelPicker.addItems(withTitles: ArchiveCompressionLevel.allCases.map(\.title))
            for picker in [formatPicker, levelPicker] {
                picker.target = self
                picker.action = #selector(controlChanged)
            }
            let formatLabel = L("压缩格式", "Format")
            let levelLabel = L("压缩级别", "Compression Level")
            formatPicker.setAccessibilityLabel(formatLabel)
            levelPicker.setAccessibilityLabel(levelLabel)
            let formatRow = NSStackView(views: [
                NSTextField(labelWithString: formatLabel), formatPicker,
                NSTextField(labelWithString: levelLabel), levelPicker
            ])
            formatRow.alignment = .centerY
            formatRow.spacing = 10
            addArrangedSubview(formatRow)
            setCustomSpacing(14, after: formatRow)
        }

        let flags: [ArchiveFlag]
        if isPreferences {
            flags = action == .compress ? action.flags + [.showQuickCompress] : action.flags + [.previewOnOpen]
        } else {
            flags = action.flags
        }
        for flag in flags {
            let checkbox = NSButton(checkboxWithTitle: flag.title, target: self, action: #selector(controlChanged))
            checkbox.tag = flag.rawValue
            checkboxes[flag] = checkbox
            addArrangedSubview(checkbox)
            if flag == .skipHidden { setCustomSpacing(13, after: checkbox) }
        }
        syncControls()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setEnabled(_ enabled: Bool) {
        formatPicker.isEnabled = enabled
        levelPicker.isEnabled = enabled
        checkboxes.values.forEach { $0.isEnabled = enabled }
    }

    func setEnabled(_ enabled: Bool, for flag: ArchiveFlag) {
        checkboxes[flag]?.isEnabled = enabled
    }

    private func syncControls() {
        if action == .compress {
            formatPicker.selectItem(at: ArchiveFormat.allCases.firstIndex(of: settings.format) ?? 0)
            levelPicker.selectItem(at: ArchiveCompressionLevel.allCases.firstIndex(of: settings.level) ?? 1)
        }
        for (flag, checkbox) in checkboxes {
            checkbox.state = settings.flags.includes(flag) ? .on : .off
        }
    }

    @objc private func controlChanged(_ sender: NSControl) {
        var updated = settings
        if sender === formatPicker {
            updated.format = ArchiveFormat.allCases[formatPicker.indexOfSelectedItem]
        } else if sender === levelPicker {
            updated.level = ArchiveCompressionLevel.allCases[levelPicker.indexOfSelectedItem]
        } else if let button = sender as? NSButton, let flag = ArchiveFlag(rawValue: button.tag) {
            updated.flags.set(flag, enabled: button.state == .on)
        }
        settings = updated
        onChange?(settings)
    }
}
