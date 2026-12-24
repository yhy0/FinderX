import AppKit

/// Separate opt-in developer window. Does not change app settings, production motion tokens,
/// files, or the current workspace. The main view menu is its only entry point.
@MainActor
final class MotionLabWindowController: NSWindowController, NSWindowDelegate {
    static let shared = MotionLabWindowController()
    private let preview = MotionLabPreviewView(frame: .zero)
    private let meter = MotionLabFrameMeter()
    private let result = NSTextField(wrappingLabelWithString: "")
    private let scene = NSSegmentedControl(labels: [L("分区", "Workspace"), L("导航", "Navigation"), L("文件流转", "Object flow"), L("剪贴板", "Clipboard"), L("暂存架", "Shelf")],
                                           trackingMode: .selectOne, target: nil, action: nil)
    private let variant = NSSegmentedControl(labels: [L("A 克制", "A Restrained"), L("B 液态", "B Liquid"), L("C 表现力", "C Expressive")],
                                             trackingMode: .selectOne, target: nil, action: nil)
    private let rate = NSPopUpButton()
    private let measureButton = NSButton(title: L("测试 3 秒", "Measure 3s"), target: nil, action: nil)
    private var repeatTimer: Timer?

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 500),
                              styleMask: [.titled,.closable,.resizable,.miniaturizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = L("Finder X · 动效实验室", "Finder X · Motion Lab")
        window.minSize = NSSize(width: 530, height: 440)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        setup()
    }
    required init?(coder: NSCoder) { nil }

    @objc func present(_ sender: Any?) {
        showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
    }

    private func setup() {
        guard let window else { return }
        let content = NSView()
        window.contentView = content
        let heading = NSTextField(labelWithString: "Finder X · Living Glass")
        heading.font = .systemFont(ofSize: 22, weight: .semibold)
        let note = NSTextField(wrappingLabelWithString: L(
            "同一场景、不同动效；仅演示，不会操作真实文件或改动应用设置。",
            "Compare motion variants on the same scene; no real files or app settings are changed."))
        note.textColor = .secondaryLabelColor
        scene.selectedSegment = 0; scene.target = self; scene.action = #selector(changeScene)
        variant.selectedSegment = 1; variant.target = self; variant.action = #selector(changeVariant)
        let play = NSButton(title: L("播放 / 反向", "Play / Reverse"), target: self, action: #selector(playMotion))
        rate.addItems(withTitles: [L("自动刷新率", "Auto refresh"), "60 Hz", "120 Hz"])
        measureButton.target = self; measureButton.action = #selector(measure)
        let controls = NSStackView(views: [play, rate, measureButton])
        controls.alignment = .centerY; controls.spacing = 8
        result.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        result.textColor = .secondaryLabelColor
        result.stringValue = L("帧率：等待测量（显示链回调，不等同于 GPU 实际呈现帧）",
                               "Frame cadence: waiting (display-link callbacks, not GPU-presented FPS)")
        let stack = NSStackView(views: [heading,note,scene,variant,preview,controls,result])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        preview.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            preview.widthAnchor.constraint(equalTo: stack.widthAnchor),
            preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 175),
            note.widthAnchor.constraint(equalTo: stack.widthAnchor), result.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        preview.setContentHuggingPriority(.defaultLow, for: .vertical)
        heading.setContentHuggingPriority(.required, for: .vertical)
        result.setContentHuggingPriority(.required, for: .vertical)
    }
    @objc private func changeScene() {
        stopMeasurement()
        preview.scene = MotionLabPreviewView.Scene(rawValue: scene.selectedSegment) ?? .workspace
    }
    @objc private func changeVariant() {
        stopMeasurement()
        preview.variant = MotionLabPreviewView.Variant(rawValue: variant.selectedSegment) ?? .liquid
    }
    @objc private func playMotion() { preview.play() }
    @objc private func measure() {
        stopMeasurement()
        guard !FinderMotion.shouldReduceMotion else {
            result.stringValue = L("已开启减少动态效果，跳过动画测量。", "Reduce Motion is enabled; animation measurement skipped.")
            return
        }
        let requested: Int? = rate.indexOfSelectedItem == 0 ? nil : (rate.indexOfSelectedItem == 1 ? 60 : 120)
        guard meter.start(view: preview, requestedFPS: requested, completion: { [weak self] sample in
            guard let self else { return }
            self.stopMeasurement()
            if sample.frames < 2 {
                self.result.stringValue = L("没有收到有效的显示回调，请确保窗口可见。", "No display callbacks; keep the lab window visible.")
            } else {
                self.result.stringValue = String(format: L("目标 %d Hz · 回调 %.1f fps · P95 %.1f ms · 最大 %.1f ms（%d 帧）", "Target %d Hz · callbacks %.1f fps · P95 %.1f ms · max %.1f ms (%d frames)"),
                                                 sample.targetFPS,sample.fps,sample.p95Milliseconds,sample.maxMilliseconds,sample.frames)
                if let resources = sample.resources {
                    self.result.stringValue += "\n" + String(format: L(
                        "全进程 CPU %.1f%%（单核=100%%）· 内存 %.1f → %.1f MiB · 采样峰值 %.1f · RSS %.1f MiB",
                        "Process CPU %.1f%% (one core=100%%) · footprint %.1f → %.1f MiB · sampled peak %.1f · RSS %.1f MiB"),
                        resources.cpuPercent, resources.initialFootprintMiB, resources.finalFootprintMiB, resources.peakFootprintMiB, resources.finalRSSMiB)
                }
            }
        }) else {
            result.stringValue = L("显示链测量需要 macOS 14+ 与可见窗口。", "Display-link measurement requires macOS 14+ and a visible window.")
            return
        }
        result.stringValue = L("正在采样显示链回调…", "Sampling display-link callbacks…")
        measureButton.isEnabled = false
        preview.play()
        let timer = Timer(timeInterval: 0.43, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.preview.play() }
        }
        RunLoop.main.add(timer, forMode: .common)
        repeatTimer = timer
    }
    private func stopMeasurement() {
        repeatTimer?.invalidate(); repeatTimer = nil
        meter.stop()
        measureButton.isEnabled = true
    }
    func windowWillClose(_ notification: Notification) { stopMeasurement() }
}
