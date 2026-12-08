import AppKit
import Foundation

struct BenchmarkResult {
    let name: String
    let value: String
    let threshold: String
    let passed: Bool
}

@main
struct PerformanceBenchmark {
    static func main() {
        print("============================================================")
        print("  Finder X — 整体性能与响应速度自动化基准测试")
        print("============================================================")
        print("时间: \(ISO8601DateFormatter().string(from: Date()))")
        print("系统: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        print("CPU 核心数: \(ProcessInfo.processInfo.processorCount)")
        print("")

        var results: [BenchmarkResult] = []
        let fm = FileManager.default
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("FinderX_PerfBench_\(UUID().uuidString)")

        defer {
            try? fm.removeItem(at: tempRoot)
        }

        do {
            try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)

            // 1. Binary size check
            let appBinary = URL(fileURLWithPath: "/Users/yhy/Documents/Github/FinderX/Finder X.app/Contents/MacOS/FinderX")
            if let attrs = try? fm.attributesOfItem(atPath: appBinary.path),
               let size = attrs[.size] as? Int64 {
                let kb = Double(size) / 1024.0
                results.append(BenchmarkResult(
                    name: "1. 原生可执行文件体积",
                    value: String(format: "%.1f KB", kb),
                    threshold: "< 2048 KB",
                    passed: kb < 2048
                ))
            }

            // 2. Generate 2,000 test files + 50 folders
            let fileCount = 2_000
            let folderCount = 50
            let genStart = CFAbsoluteTimeGetCurrent()
            let sampleData = Data("Finder X Performance Benchmark Sample Content\n".utf8)
            for i in 0..<folderCount {
                let dir = tempRoot.appendingPathComponent(String(format: "Folder_%03d", i))
                try fm.createDirectory(at: dir, withIntermediateDirectories: false)
                if i < 10 {
                    for j in 0..<20 {
                        let nested = dir.appendingPathComponent("nested_\(j).txt")
                        fm.createFile(atPath: nested.path, contents: sampleData)
                    }
                }
            }
            let exts = ["txt", "md", "swift", "json", "csv", "log"]
            for i in 0..<fileCount {
                let ext = exts[i % exts.count]
                let file = tempRoot.appendingPathComponent(String(format: "item_%04d.%@", i, ext))
                fm.createFile(atPath: file.path, contents: sampleData)
            }
            let genMs = (CFAbsoluteTimeGetCurrent() - genStart) * 1000.0
            print(String(format: "[准备] 已生成 %d 个测试项目（耗时 %.1f ms）", fileCount + folderCount, genMs))

            // 3. Directory Enumeration + FileItem Metadata Parsing
            let scanStart = CFAbsoluteTimeGetCurrent()
            let urls = try fm.contentsOfDirectory(
                at: tempRoot,
                includingPropertiesForKeys: Array(FileItem.resourceKeys),
                options: []
            )
            let items = urls.compactMap { FileItem(url: $0) }
            let scanMs = (CFAbsoluteTimeGetCurrent() - scanStart) * 1000.0
            let throughput = Double(items.count) / max(0.001, scanMs / 1000.0)
            results.append(BenchmarkResult(
                name: "2. 2,050 项目录扫描与元数据解析",
                value: String(format: "%.2f ms (%.0f 项/秒)", scanMs, throughput),
                threshold: "< 250 ms",
                passed: scanMs < 250
            ))

            // 4. Sorting Latency across all 4 columns (target: < 16ms for 60fps responsiveness)
            var totalSortMs: Double = 0
            for col in FileSortColumn.allCases {
                let s = CFAbsoluteTimeGetCurrent()
                _ = FileItem.sort(items, by: col, ascending: true, foldersFirst: true)
                totalSortMs += (CFAbsoluteTimeGetCurrent() - s) * 1000.0
            }
            let avgSortMs = totalSortMs / Double(FileSortColumn.allCases.count)
            results.append(BenchmarkResult(
                name: "3. 四列排序平均响应 (2,050 项)",
                value: String(format: "%.2f ms", avgSortMs),
                threshold: "< 16 ms (60fps)",
                passed: avgSortMs < 16.0
            ))

            // 5. Real-time Keyword Filtering Latency
            let filterStart = CFAbsoluteTimeGetCurrent()
            let iterations = 20
            var matchedCount = 0
            for k in 0..<iterations {
                let needle = k % 2 == 0 ? "item_01" : ".swift"
                matchedCount = items.filter { $0.name.lowercased().contains(needle) }.count
            }
            let avgFilterMs = ((CFAbsoluteTimeGetCurrent() - filterStart) * 1000.0) / Double(iterations)
            results.append(BenchmarkResult(
                name: "4. 实时过滤搜索响应 (命中 \(matchedCount) 项)",
                value: String(format: "%.3f ms", avgFilterMs),
                threshold: "< 5 ms",
                passed: avgFilterMs < 5.0
            ))

            // 6. Native FileOperations Batch Create / Rename / Copy / Move
            let opsDir = tempRoot.appendingPathComponent("_ops_test")
            let destDir = tempRoot.appendingPathComponent("_ops_dest")
            try fm.createDirectory(at: opsDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

            let opsStart = CFAbsoluteTimeGetCurrent()
            var created: [URL] = []
            for i in 0..<50 {
                let u = try FileOperations.createItem(template: .plainText, in: opsDir, customName: "bench_\(i).txt")
                let renamed = try FileOperations.rename(url: u, to: "renamed_\(i).txt")
                created.append(renamed)
            }
            _ = try FileOperations.transfer(urls: created, to: destDir, copy: true)
            _ = try FileOperations.transfer(urls: created, to: destDir, copy: false)
            let opsMs = (CFAbsoluteTimeGetCurrent() - opsStart) * 1000.0
            results.append(BenchmarkResult(
                name: "5. 批量文件操作 (50 创建+重命名+复制+移动)",
                value: String(format: "%.2f ms", opsMs),
                threshold: "< 300 ms",
                passed: opsMs < 300
            ))

            // 7. FolderSizeCalculator Cold vs Cached Latency
            let calcTarget = tempRoot.appendingPathComponent("Folder_000")
            FolderSizeCalculator.shared.invalidateAll()
            let coldSem = DispatchSemaphore(value: 0)
            let coldStart = CFAbsoluteTimeGetCurrent()
            var coldMs: Double = 0
            FolderSizeCalculator.shared.calculateSize(for: calcTarget) { _, _ in
                coldMs = (CFAbsoluteTimeGetCurrent() - coldStart) * 1000.0
                coldSem.signal()
            }
            let deadline = Date().addingTimeInterval(3.0)
            while coldSem.wait(timeout: .now()) == .timedOut && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            }

            let cacheStart = CFAbsoluteTimeGetCurrent()
            let cachedBytes = FolderSizeCalculator.shared.cachedSize(for: calcTarget)
            let cacheMs = (CFAbsoluteTimeGetCurrent() - cacheStart) * 1000.0
            results.append(BenchmarkResult(
                name: "6. 文件夹大小计算 (冷算 / 缓存命中)",
                value: String(format: "%.2f ms / %.4f ms (%d B)", coldMs, cacheMs, cachedBytes ?? -1),
                threshold: "缓存 < 1 ms",
                passed: cachedBytes != nil && cacheMs < 1.0
            ))

            // 8. DirectoryWatcher End-to-End Event Latency (includes 250ms debounce)
            let watchDir = tempRoot.appendingPathComponent("_watch_test")
            try fm.createDirectory(at: watchDir, withIntermediateDirectories: true)
            var watcherFiredAt: CFAbsoluteTime?
            let watcher = DirectoryWatcher(url: watchDir) {
                if watcherFiredAt == nil {
                    watcherFiredAt = CFAbsoluteTimeGetCurrent()
                }
            }
            let writeTime = CFAbsoluteTimeGetCurrent()
            let triggerFile = watchDir.appendingPathComponent("trigger.txt")
            fm.createFile(atPath: triggerFile.path, contents: sampleData)
            let watchDeadline = Date().addingTimeInterval(1.5)
            while watcherFiredAt == nil && Date() < watchDeadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            watcher.stop()
            let watchMs = watcherFiredAt.map { ($0 - writeTime) * 1000.0 } ?? -1
            results.append(BenchmarkResult(
                name: "7. 目录变更监听端到端响应 (含 250ms 防抖)",
                value: watchMs >= 0 ? String(format: "%.1f ms", watchMs) : "超时",
                threshold: "< 500 ms",
                passed: watchMs >= 0 && watchMs < 500
            ))

            // 9. Process Memory Footprint (RSS)
            var info = mach_task_basic_info()
            var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.stride / MemoryLayout<integer_t>.stride)
            let kerr = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
                }
            }
            if kerr == KERN_SUCCESS {
                let rssMB = Double(info.resident_size) / (1024.0 * 1024.0)
                results.append(BenchmarkResult(
                    name: "8. 核心模块压测后内存占用 (RSS)",
                    value: String(format: "%.1f MB", rssMB),
                    threshold: "< 120 MB",
                    passed: rssMB < 120
                ))
            }

        } catch {
            fputs("基准测试执行失败: \(error)\n", stderr)
            exit(1)
        }

        print("")
        print("测试项目                                        | 实测结果                       | 目标阈值          | 状态")
        print("------------------------------------------------+--------------------------------+-------------------+------")
        var allPassed = true
        for r in results {
            if !r.passed { allPassed = false }
            let status = r.passed ? "PASS" : "WARN"
            print("\(pad(r.name, 46)) | \(pad(r.value, 30)) | \(pad(r.threshold, 17)) | \(status)")
        }
        print("------------------------------------------------+--------------------------------+-------------------+------")
        print(allPassed ? "✅ 全部性能与响应检测均达标！" : "⚠️ 部分指标超出目标阈值，请检查。")
        exit(allPassed ? 0 : 1)
    }

    private static func pad(_ text: String, _ width: Int) -> String {
        var displayWidth = 0
        for scalar in text.unicodeScalars {
            displayWidth += scalar.value > 0x2E80 ? 2 : 1
        }
        let spaces = max(0, width - displayWidth)
        return text + String(repeating: " ", count: spaces)
    }
}
