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
    private let benchMode = NSSegmentedControl(labels: [L("常规", "Standard"), L("快速反转", "Rapid Reversal"), L("动画重叠", "Overlap"), L("空闲基线", "Idle Baseline")],
                                               trackingMode: .selectOne, target: nil, action: nil)
    private let rate = NSPopUpButton()
    private let measureButton = NSButton(title: L("测试 3 秒", "Measure 3s"), target: nil, action: nil)
    private var repeatTimer: Timer?
    private var idleWork: DispatchWorkItem?
    private var triggerCount = 0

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
        benchMode.selectedSegment = 0; benchMode.target = self; benchMode.action = #selector(changeBenchMode)
        let play = NSButton(title: L("播放 / 反向", "Play / Reverse"), target: self, action: #selector(playMotion))
        rate.addItems(withTitles: [L("自动刷新率", "Auto refresh"), "60 Hz", "120 Hz"])
        measureButton.target = self; measureButton.action = #selector(measure)
        let controls = NSStackView(views: [play, rate, measureButton])
        controls.alignment = .centerY; controls.spacing = 8
        result.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        result.textColor = .secondaryLabelColor
        result.stringValue = L("帧率：等待测量（支持常规、快速反转、多动画重叠与零定时器空闲基线）",
                               "Cadence: waiting (supports Standard, Rapid Reversal, Overlap, and zero-timer Idle Baseline)")
        let stack = NSStackView(views: [heading,note,scene,variant,benchMode,preview,controls,result])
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
    @objc private func changeBenchMode() {
        stopMeasurement()
    }
    @objc private func playMotion() { preview.play() }
    @objc private func measure() {
        stopMeasurement()
        let modeIndex = benchMode.selectedSegment
        if modeIndex == 3 {
            runIdleBaselineMeasurement()
            return
        }
        guard !FinderMotion.shouldReduceMotion else {
            result.stringValue = L("已开启减少动态效果，跳过动画测量。", "Reduce Motion is enabled; animation measurement skipped.")
            return
        }
        let modeLabel: String
        let interval: TimeInterval
        switch modeIndex {
        case 1:
            modeLabel = L("快速反转", "Rapid Reversal")
            interval = 0.11
        case 2:
            modeLabel = L("动画重叠", "Overlap")
            interval = 0.16
        default:
            modeLabel = L("常规", "Standard")
            interval = 0.43
        }
        triggerCount = 0
        let requested: Int? = rate.indexOfSelectedItem == 0 ? nil : (rate.indexOfSelectedItem == 1 ? 60 : 120)
        guard meter.start(view: preview, requestedFPS: requested, completion: { [weak self] sample in
            guard let self else { return }
            let count = self.triggerCount
            self.stopMeasurement()
            if sample.frames < 2 {
                self.result.stringValue = L("没有收到有效的显示回调，请确保窗口可见。", "No display callbacks; keep the lab window visible.")
            } else {
                self.result.stringValue = String(format: L("[%@] 目标 %d Hz · 回调 %.1f fps · P95 %.1f ms · 最大 %.1f ms · 掉帧 %d/%d（触发 %d 次）", "[%@] Target %d Hz · %.1f fps · P95 %.1f ms · max %.1f ms · drops %d/%d (%d triggers)"),
                                                 modeLabel, sample.targetFPS, sample.fps, sample.p95Milliseconds, sample.maxMilliseconds, sample.droppedFrames, sample.frames, count)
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
        result.stringValue = L("正在运行「\(modeLabel)」3 秒压测…", "Running \(modeLabel) 3s benchmark…")
        measureButton.isEnabled = false
        fireBenchmarkStep(modeIndex: modeIndex)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.fireBenchmarkStep(modeIndex: modeIndex) }
        }
        RunLoop.main.add(timer, forMode: .common)
        repeatTimer = timer
    }

    private func fireBenchmarkStep(modeIndex: Int) {
        triggerCount += 1
        if modeIndex == 2 {
            preview.triggerOverlapPulse()
        } else {
            preview.play()
        }
    }

    /// Measures pure idle process CPU and memory footprint for 3 seconds with zero active
    /// animations, zero CADisplayLink callbacks, and zero repeating timers.
    private func runIdleBaselineMeasurement() {
        preview.reset()
        guard let start = MotionLabResourceSample.read() else {
            result.stringValue = L("无法读取进程资源基线。", "Unable to read process resource baseline.")
            return
        }
        measureButton.isEnabled = false
        result.stringValue = L("正在静默采样 3 秒空闲基线（零动画、零显示链、零定时器）…", "Measuring 3s idle baseline (zero animations, zero display link, zero timers)…")
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.idleWork = nil
            self.measureButton.isEnabled = true
            guard let end = MotionLabResourceSample.read(),
                  let report = MotionLabResourceReport.calculate(start: start, end: end, sampledPeak: max(start.footprintMiB, end.footprintMiB)) else {
                self.result.stringValue = L("空闲基线采样失败。", "Idle baseline sampling failed.")
                return
            }
            self.result.stringValue = String(format: L(
                "[空闲基线 3s] 全进程 CPU %.2f%%（单核=100%%）· 内存 %.1f → %.1f MiB · RSS %.1f MiB（无动画、无显示链回调）",
                "[Idle Baseline 3s] Process CPU %.2f%% (one core=100%%) · footprint %.1f → %.1f MiB · RSS %.1f MiB (zero animations/display-link)"),
                report.cpuPercent, report.initialFootprintMiB, report.finalFootprintMiB, report.finalRSSMiB)
        }
        idleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
    }

    private func stopMeasurement() {
        repeatTimer?.invalidate(); repeatTimer = nil
        idleWork?.cancel(); idleWork = nil
        meter.stop()
        measureButton.isEnabled = true
    }
    func windowWillClose(_ notification: Notification) { stopMeasurement() }
}
