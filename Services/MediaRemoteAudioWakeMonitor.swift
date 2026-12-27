import CoreAudio
import Foundation

/// A public CoreAudio property observer, not an audio tap. It observes only
/// process-object membership and the boolean "running output" state. A
/// settled change wakes the Now Playing recovery probe; quiet audio creates
/// no repeating timer and a brief beep does not wake it.
final class MediaRemoteAudioWakeMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.FinderX.mediaAudioWake", qos: .utility)
    private let maxObjects = 128
    private var listListener: AudioObjectPropertyListenerBlock?
    private var outputListeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var callback: (@Sendable () -> Void)?
    private var availabilityCallback: (@Sendable (Bool) -> Void)?
    private var lastAvailability: Bool?
    private var pending: DispatchWorkItem?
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
                self?.schedule(epoch: epoch)
            }
            var address = Self.listAddress
            let system = AudioObjectID(kAudioObjectSystemObject)
            guard AudioObjectAddPropertyListenerBlock(system, &address, queue, listener) == noErr else {
                self.callback = nil
                reportAvailability(false)
                return
            }
            listListener = listener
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

    private func schedule(epoch: UInt64) {
        guard generation == epoch, callback != nil, pending == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == epoch else { return }
            self.pending = nil
            self.reconcile(epoch: epoch)
        }
        pending = work
        queue.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func reconcile(epoch: UInt64) {
        guard #available(macOS 14.2, *), generation == epoch, callback != nil else { return }
        var list = Self.listAddress
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        let stride = MemoryLayout<AudioObjectID>.stride
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr,
              Int(size) % stride == 0, Int(size) / stride <= maxObjects else {
            // A failed or oversized inventory is not a verified idle transition.
            reportAvailability(false)
            return
        }
        var ids = [AudioObjectID](repeating: kAudioObjectUnknown, count: Int(size) / stride)
        if !ids.isEmpty {
            let result = ids.withUnsafeMutableBytes { raw in
                AudioObjectGetPropertyData(system, &list, 0, nil, &size, raw.baseAddress!)
            }
            guard result == noErr, Int(size) % stride == 0, Int(size) / stride <= ids.count else { reportAvailability(false); return }
            ids = Array(ids.prefix(Int(size) / stride))
        }
        let current = Set(ids.filter { $0 != kAudioObjectUnknown })
        for id in Array(outputListeners.keys) where !current.contains(id) {
            if let block = outputListeners.removeValue(forKey: id) {
                var address = Self.outputAddress
                _ = AudioObjectRemovePropertyListenerBlock(id, &address, queue, block)
            }
        }
        var active = Set<AudioObjectID>()
        var allReadable = true
        for id in current {
            var address = Self.outputAddress
            if outputListeners[id] == nil {
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    self?.schedule(epoch: epoch)
                }
                if AudioObjectAddPropertyListenerBlock(id, &address, queue, block) == noErr {
                    outputListeners[id] = block
                }
            }
            var value: UInt32 = 0
            var bytes = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(id, &address, 0, nil, &bytes, &value) == noErr {
                if value != 0 { active.insert(id) }
            } else {
                allReadable = false
                // Unknown is not evidence a running output stopped.
                if previousActive?.contains(id) == true { active.insert(id) }
            }
        }
        reportAvailability(allReadable && outputListeners.count == current.count)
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
