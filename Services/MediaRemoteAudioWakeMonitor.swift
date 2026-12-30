import CoreAudio
import Foundation

/// 基于 CoreAudio 公开属性监听器的增量音频唤醒器（非 Audio Tap）。
/// 将「进程对象列表变更」与「单进程输出状态变更」解耦为 O(1) 增量检查，
/// 避免每次任意进程音频属性波动都重跑全系统所有 AudioObject 的跨进程 HAL 枚举。
final class MediaRemoteAudioWakeMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.FinderX.mediaAudioWake", qos: .utility)
    private let maxObjects = 128
    private var listListener: AudioObjectPropertyListenerBlock?
    private var outputListeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var knownObjects: Set<AudioObjectID> = []
    private var callback: (@Sendable () -> Void)?
    private var availabilityCallback: (@Sendable (Bool) -> Void)?
    private var lastAvailability: Bool?
    private var pending: DispatchWorkItem?
    private var pendingFireAt: TimeInterval = .infinity
    private var needsListReconcile = false
    private var dirtyOutputIDs: Set<AudioObjectID> = []
    private var previousActive: Set<AudioObjectID>?
    private var generation: UInt64 = 0

    func start(onWake callback: @escaping @Sendable () -> Void, availability: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            stopNow()
            self.availabilityCallback = availability
            guard #available(macOS 14.2, *) else { reportAvailability(false); return }
            self.callback = callback
            let epoch = generation
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.scheduleListReconcile(epoch: epoch)
            }
            var address = Self.listAddress
            let system = AudioObjectID(kAudioObjectSystemObject)
            guard AudioObjectAddPropertyListenerBlock(system, &address, queue, listener) == noErr else {
                self.callback = nil
                reportAvailability(false)
                return
            }
            listListener = listener
            needsListReconcile = true
            reconcile(epoch: epoch)
        }
    }

    func stop() { queue.async { [self] in stopNow() } }

    private static var listAddress: AudioObjectPropertyAddress {
        .init(mSelector: kAudioHardwarePropertyProcessObjectList,
              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static var outputAddress: AudioObjectPropertyAddress {
        .init(mSelector: kAudioProcessPropertyIsRunningOutput,
              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private func scheduleListReconcile(epoch: UInt64) {
        guard generation == epoch, callback != nil else { return }
        needsListReconcile = true
        // 进程音频对象列表变化采用 0.75s 合并防抖，屏蔽后台应用频繁创建/释放短音频对象引发的震荡。
        scheduleFlush(epoch: epoch, delay: 0.75)
    }

    private func scheduleOutputCheck(id: AudioObjectID, epoch: UInt64) {
        guard generation == epoch, callback != nil else { return }
        dirtyOutputIDs.insert(id)
        // 具体播放输出状态变化保持 0.35s 快速响应，保证起播/暂停/切歌即时唤醒灵动岛。
        scheduleFlush(epoch: epoch, delay: 0.35)
    }

    private func scheduleFlush(epoch: UInt64, delay: TimeInterval) {
        let target = ProcessInfo.processInfo.systemUptime + delay
        if pending != nil && target >= pendingFireAt { return }
        pending?.cancel()
        pendingFireAt = target
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == epoch else { return }
            self.pending = nil
            self.pendingFireAt = .infinity
            self.reconcile(epoch: epoch)
        }
        pending = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func readRunningOutput(for id: AudioObjectID) -> Bool? {
        var address = Self.outputAddress
        var value: UInt32 = 0
        var bytes = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &bytes, &value) == noErr else { return nil }
        return value != 0
    }

    private func reconcile(epoch: UInt64) {
        guard #available(macOS 14.2, *), generation == epoch, callback != nil else { return }
        let doList = needsListReconcile || previousActive == nil
        var dirty = dirtyOutputIDs
        needsListReconcile = false
        dirtyOutputIDs.removeAll(keepingCapacity: true)

        var active = previousActive ?? Set<AudioObjectID>()
        var allReadable = true

        if doList {
            var list = Self.listAddress
            let system = AudioObjectID(kAudioObjectSystemObject)
            var size: UInt32 = 0
            let stride = MemoryLayout<AudioObjectID>.stride
            guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr,
                  Int(size) % stride == 0, Int(size) / stride <= maxObjects else {
                reportAvailability(false)
                return
            }
            var ids = [AudioObjectID](repeating: kAudioObjectUnknown, count: Int(size) / stride)
            if !ids.isEmpty {
                let result = ids.withUnsafeMutableBytes { raw in
                    AudioObjectGetPropertyData(system, &list, 0, nil, &size, raw.baseAddress!)
                }
                guard result == noErr, Int(size) % stride == 0, Int(size) / stride <= ids.count else {
                    reportAvailability(false)
                    return
                }
                ids = Array(ids.prefix(Int(size) / stride))
            }
            let current = Set(ids.filter { $0 != kAudioObjectUnknown })

            // 1. 仅移除已退出进程的监听器并从活跃集合剔除。
            for removedID in knownObjects.subtracting(current) {
                if let block = outputListeners.removeValue(forKey: removedID) {
                    var address = Self.outputAddress
                    _ = AudioObjectRemovePropertyListenerBlock(removedID, &address, queue, block)
                }
                active.remove(removedID)
                dirty.remove(removedID)
            }

            // 2. 仅对新加入的进程对象注册监听并读取初始状态；存量已挂监听对象无需重复 HAL IPC 轮询。
            let added = current.subtracting(knownObjects)
            for id in added {
                var address = Self.outputAddress
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    self?.scheduleOutputCheck(id: id, epoch: epoch)
                }
                if AudioObjectAddPropertyListenerBlock(id, &address, queue, block) == noErr {
                    outputListeners[id] = block
                }
                dirty.insert(id)
            }
            // 对历史因临时失败未成功挂上监听的对象做一次补挂。
            for id in current where outputListeners[id] == nil && !added.contains(id) {
                var address = Self.outputAddress
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    self?.scheduleOutputCheck(id: id, epoch: epoch)
                }
                if AudioObjectAddPropertyListenerBlock(id, &address, queue, block) == noErr {
                    outputListeners[id] = block
                    dirty.insert(id)
                }
            }
            knownObjects = current
        }

        // 3. 仅查询本次实际发生变更或新加入的 AudioObject（O(k) 而非全系统 O(N)）。
        for id in dirty where knownObjects.contains(id) {
            if let running = readRunningOutput(for: id) {
                if running { active.insert(id) } else { active.remove(id) }
            } else {
                allReadable = false
            }
        }

        reportAvailability(allReadable && outputListeners.count == knownObjects.count)
        let changed = Self.shouldWake(previous: previousActive, current: active)
        previousActive = active
        if changed { callback?() }
    }

    static func shouldWake(previous: Set<AudioObjectID>?, current: Set<AudioObjectID>) -> Bool {
        previous.map { $0 != current } ?? false
    }

    private func reportAvailability(_ available: Bool) {
        guard lastAvailability != available else { return }
        lastAvailability = available
        availabilityCallback?(available)
    }

    private func stopNow() {
        generation &+= 1
        pending?.cancel(); pending = nil
        pendingFireAt = .infinity
        needsListReconcile = false
        dirtyOutputIDs.removeAll()
        knownObjects.removeAll()
        callback = nil
        availabilityCallback = nil
        lastAvailability = nil
        previousActive = nil
        for (id, block) in outputListeners {
            var address = Self.outputAddress
            _ = AudioObjectRemovePropertyListenerBlock(id, &address, queue, block)
        }
        outputListeners.removeAll()
        if let block = listListener {
            var address = Self.listAddress
            _ = AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
        }
        listListener = nil
    }
}
