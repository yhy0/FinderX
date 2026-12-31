import AppKit
import CoreGraphics
import IOKit
import Darwin

/// Hardware only: never change gamma, draw a shade, or guess which monitor
/// belongs to a DDC endpoint. All I/O (including DDC delays) is serial and off main.
final class DisplayBrightnessService: @unchecked Sendable {
    static let shared = DisplayBrightnessService()
    struct Display: Equatable, Sendable {
        let id: UInt32
        let name: String
        let identity: String
        let builtIn: Bool
        let level: Double?
        let route: Route?
        let topology: UInt64
        init(id: UInt32, name: String, identity: String, builtIn: Bool, level: Double?, route: Route?, topology: UInt64 = 0) {
            self.id = id; self.name = name; self.identity = identity; self.builtIn = builtIn
            self.level = level; self.route = route; self.topology = topology
        }
    }
    /// Cancel unsent requests on close, screen lock or reconfiguration.
    final class WriteLease: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        var valid: Bool { lock.lock(); defer { lock.unlock() }; return !cancelled }
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    }
    private let topologyLock = NSLock()
    private var topologyGeneration: UInt64 = 0
    private var topology: UInt64 { topologyLock.lock(); defer { topologyLock.unlock() }; return topologyGeneration }
    private func topologyChanged() {
        topologyLock.lock()
        topologyGeneration &+= 1
        topologyLock.unlock()
        // 显示器拓扑变化时清空旧的 DDC 最大值缓存与待写目标，避免误用旧端口参数。
        writeStateLock.lock()
        ddcMaximumCache.removeAll()
        pendingWrites.removeAll()
        writeStateLock.unlock()
    }
    private struct PendingWrite {
        let display: Display
        let level: Double
        let lease: WriteLease
        let verifyReadback: Bool
        let ticket: UInt64
        let completion: @MainActor (Double?) -> Void
    }
    private struct DDCMaxCacheEntry {
        let identity: String
        let topology: UInt64
        let maximum: UInt16
    }
    private let writeStateLock = NSLock()
    private var pendingWrites: [UInt32: PendingWrite] = [:]
    private var activeWriters: Swift.Set<UInt32> = []
    private var writeTicketCounter: UInt64 = 0
    private var ddcMaximumCache: [UInt32: DDCMaxCacheEntry] = [:]
    private init() {
        CGDisplayRegisterReconfigurationCallback({ _,_,context in
            guard let context else { return }
            Unmanaged<DisplayBrightnessService>.fromOpaque(context).takeUnretainedValue().topologyChanged()
        },Unmanaged.passUnretained(self).toOpaque())
    }
    enum Route: Equatable, Sendable { case native, ddc(UInt64, String) }
    private let queue = DispatchQueue(label: "FinderX.display-brightness", qos: .userInitiated)
    private let displayServices = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private let coreDisplay = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY)
    private let ioKit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32
    private typealias Info = @convention(c) (UInt32) -> Unmanaged<CFDictionary>?
    private typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias I2C = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> Int32
    private func symbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, _: T.Type) -> T? {
        guard let handle, let p = dlsym(handle, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }
    static func identity(_ id: UInt32) -> String? {
        guard CGDisplayIsOnline(id) != 0, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }
    /// Require the same physical framebuffer port and a unique external
    /// service, not enumeration order, display name, or a low-score EDID guess.
    static func port(framebufferPath: String) -> String? {
        let components = framebufferPath.split(separator: "/")
        guard let index = components.firstIndex(where: { $0.hasPrefix("dispext") && $0.contains("@") }) else { return nil }
        return String(components[index].split(separator: "@")[0])
    }
    static func matches(port: String, proxyPath: String) -> Bool {
        proxyPath.split(separator: "/").contains { $0.hasPrefix(port + ":dcpav-service-epic:") }
    }
    private func nativeRead(_ id: UInt32) -> Double? {
        guard let get = symbol(displayServices, "DisplayServicesGetBrightness", Get.self),
              symbol(displayServices, "DisplayServicesSetBrightness", Set.self) != nil else { return nil }
        var value: Float = -1
        guard get(id, &value) == 0, value.isFinite, (0...1).contains(value) else { return nil }
        return Double(value)
    }
    func isCurrent(_ display: Display) -> Bool {
        topology == display.topology && Self.identity(display.id) == display.identity
    }
    private func endpoint(_ id: UInt32) -> (UInt64, String)? {
#if arch(arm64)
        guard let info = symbol(coreDisplay, "CoreDisplay_DisplayCreateInfoDictionary", Info.self),
              let dict = info(id)?.takeRetainedValue() as? [String: Any],
              let location = dict["IODisplayLocation"] as? String,
              let port = Self.port(framebufferPath: location) else { return nil }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var matches = [(UInt64, String)]()
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard IORegistryEntryCreateCFProperty(entry, "Location" as CFString, nil, 0)?.takeRetainedValue() as? String == "External" else { continue }
            var buffer = [CChar](repeating: 0, count: 4096)
            guard IORegistryEntryGetPath(entry, kIOServicePlane, &buffer) == KERN_SUCCESS else { continue }
            let path = String(cString: buffer)
            var number: UInt64 = 0
            guard Self.matches(port: port, proxyPath: path), IORegistryEntryGetRegistryEntryID(entry, &number) == KERN_SUCCESS else { continue }
            matches.append((number, path))
        }
        return matches.count == 1 ? matches[0] : nil
#else
        return nil
#endif
    }
    private func service(_ entryID: UInt64) -> CFTypeRef? {
        guard let create = symbol(ioKit, "IOAVServiceCreateWithService", Create.self) else { return nil }
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(entryID))
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        return create(nil, entry)?.takeRetainedValue()
    }
    // Wire framing derived from AppleSiliconDDC (MIT, Istvan T., 2021).
    // See license below. Restrict commands to MCCS luminance VCP 0x10.
    static func packet(value: UInt16?) -> [UInt8] {
        let payload: [UInt8] = value.map { [0x10, UInt8($0 >> 8), UInt8($0 & 255)] } ?? [0x10]
        let bytes = [UInt8(0x80 | (payload.count + 1)), UInt8(payload.count)] + payload
        return bytes + [bytes.reduce(UInt8(0x6e ^ 0x51), ^)]
    }
    static func parse(_ reply: [UInt8]) -> (current: UInt16, maximum: UInt16)? {
        guard reply.count == 11, reply[0] == 0x6e,
              reply[1] == 0x88 || reply[1] == 0x51,
              reply[2] == 0x02,
              reply[3] == 0, reply[4] == 0x10 else { return nil }
        var checked = reply; checked[1] = 0x88
        guard checked.reduce(UInt8(0x50), ^) == 0 else { return nil }
        let maximum = UInt16(reply[6]) << 8 | UInt16(reply[7])
        let current = UInt16(reply[8]) << 8 | UInt16(reply[9])
        guard maximum > 0, current <= maximum else { return nil }
        return (current, maximum)
    }
    private func send(_ service: CFTypeRef, value: UInt16?, stillValid: () -> Bool = { true }) -> Bool {
        guard let write = symbol(ioKit, "IOAVServiceWriteI2C", I2C.self) else { return false }
        var bytes = Self.packet(value: value)
        usleep(10_000)
        guard stillValid() else { return false }
        return bytes.withUnsafeMutableBytes { write(service, 0x37, 0x51, $0.baseAddress!, UInt32($0.count)) } == 0
    }
    private func read(_ service: CFTypeRef) -> (current: UInt16, maximum: UInt16)? {
        guard let read = symbol(ioKit, "IOAVServiceReadI2C", I2C.self) else { return nil }
        for _ in 0..<2 {
            guard send(service, value: nil) else { continue }
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 11)
            if reply.withUnsafeMutableBytes({ read(service, 0x37, 0x51, $0.baseAddress!, UInt32($0.count)) }) == 0,
               let parsed = Self.parse(reply) { return parsed }
        }
        return nil
    }
    @MainActor func readDisplays(completion: @escaping @MainActor ([Display]) -> Void) {
        let epoch = topology
        let displays = NSScreen.screens.sorted { a,b in
            a.frame.midX == b.frame.midX ? a.frame.midY > b.frame.midY : a.frame.midX < b.frame.midX
        }.compactMap { s -> Display? in
            guard let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                  let identity = Self.identity(id) else { return nil }
            return Display(id: id, name: s.localizedName, identity: identity, builtIn: CGDisplayIsBuiltin(id) != 0, level: nil, route: nil, topology: epoch)
        }
        queue.async {
            let result = displays.map { d -> Display in
                guard self.topology == epoch, Self.identity(d.id) == d.identity else { return d }
                if let level = self.nativeRead(d.id) {
                    return Display(id: d.id, name: d.name, identity: d.identity, builtIn: d.builtIn, level: level, route: .native, topology: epoch)
                }
                if !d.builtIn, let (entry, path) = self.endpoint(d.id),
                   let service = self.service(entry), let value = self.read(service) {
                    // 缓存已验证的 DDC 最大亮度刻度，避免拖动写入时每次额外耗时 60ms 先发读包。
                    self.writeStateLock.lock()
                    self.ddcMaximumCache[d.id] = DDCMaxCacheEntry(identity: d.identity, topology: epoch, maximum: value.maximum)
                    self.writeStateLock.unlock()
                    return Display(id: d.id, name: d.name, identity: d.identity, builtIn: false, level: Double(value.current)/Double(value.maximum), route: .ddc(entry, path), topology: epoch)
                }
                return d
            }
            DispatchQueue.main.async { completion(self.topology == epoch ? result : []) }
        }
    }
    /// 按屏幕 ID 合并最新目标值（coalesce latest target）：拖动过程中连续产生的新亮度直接覆盖未发出的旧中间值，
    /// 彻底杜绝外接屏 DDC/CI 串行队列堆积导致的“回退再慢慢自己动”。
    func set(
        _ display: Display,
        level: Double,
        lease: WriteLease,
        verifyReadback: Bool = false,
        completion: @escaping @MainActor (Double?) -> Void
    ) {
        let shouldDispatch: Bool
        writeStateLock.lock()
        writeTicketCounter &+= 1
        let ticket = writeTicketCounter
        pendingWrites[display.id] = PendingWrite(
            display: display,
            level: level,
            lease: lease,
            verifyReadback: verifyReadback,
            ticket: ticket,
            completion: completion
        )
        if activeWriters.contains(display.id) {
            shouldDispatch = false
        } else {
            activeWriters.insert(display.id)
            shouldDispatch = true
        }
        writeStateLock.unlock()

        if shouldDispatch {
            queue.async { [weak self] in
                self?.drainWrites(for: display.id)
            }
        }
    }

    private func drainWrites(for displayID: UInt32) {
        while true {
            writeStateLock.lock()
            guard let request = pendingWrites.removeValue(forKey: displayID) else {
                activeWriters.remove(displayID)
                writeStateLock.unlock()
                return
            }
            writeStateLock.unlock()

            let result = setHardware(
                request.display,
                level: request.level,
                lease: request.lease,
                verifyReadback: request.verifyReadback
            )

            // 若在写入期间用户已提交更新的目标值，则直接跳过旧中间帧的 UI 回调，继续冲刺最新目标。
            writeStateLock.lock()
            let hasNewerPending = (pendingWrites[displayID] != nil)
            writeStateLock.unlock()
            if !hasNewerPending {
                DispatchQueue.main.async {
                    request.completion(result)
                }
            }
        }
    }
    /// DDC luminance is the display's OSD setting, not a measurement of
    /// light output. Zero is a valid VCP value, while native Apple screens
    /// keep the existing nonzero safety floor to avoid turning off the panel.
    static func minimumLevel(_ route: Route?) -> Double {
        if case .ddc = route { return 0 }
        return 0.01
    }
    static func ddcTarget(level: Double, maximum: UInt16) -> UInt16 {
        UInt16((min(1, max(0, level)) * Double(maximum)).rounded())
    }
    static func authorizedLevel(_ display: Display, liveIdentity: String?, requested: Double,
                                topology: UInt64? = nil, lease: WriteLease? = nil) -> Double? {
        guard requested.isFinite, liveIdentity == display.identity, display.level != nil, display.route != nil,
              topology.map({$0 == display.topology}) ?? true, lease?.valid ?? true else { return nil }
        return min(1, max(minimumLevel(display.route), requested))
    }
    private func cachedDDCMaximum(for display: Display) -> UInt16? {
        writeStateLock.lock()
        defer { writeStateLock.unlock() }
        guard let entry = ddcMaximumCache[display.id],
              entry.identity == display.identity,
              entry.topology == display.topology,
              entry.maximum > 0 else { return nil }
        return entry.maximum
    }
    private func setHardware(_ display: Display, level: Double, lease: WriteLease, verifyReadback: Bool) -> Double? {
        func valid() -> Bool { lease.valid && topology == display.topology && Self.identity(display.id) == display.identity }
        guard valid(), let level = Self.authorizedLevel(display, liveIdentity: Self.identity(display.id), requested: level, topology: topology, lease: lease) else { return nil }
        switch display.route {
        case .native:
            guard nativeRead(display.id) != nil, valid(),
                  let set = symbol(displayServices, "DisplayServicesSetBrightness", Set.self),
                  set(display.id, Float(level)) == 0 else { return nil }
            return verifyReadback ? nativeRead(display.id) : level
        case .ddc(let entry, let path):
            guard let (liveEntry, livePath) = endpoint(display.id), liveEntry == entry, livePath == path,
                  let service = service(entry),
                  valid() else { return nil }
            let maximum: UInt16
            if let cached = cachedDDCMaximum(for: display) {
                maximum = cached
            } else if let value = read(service), valid() {
                maximum = value.maximum
                writeStateLock.lock()
                ddcMaximumCache[display.id] = DDCMaxCacheEntry(identity: display.identity, topology: display.topology, maximum: value.maximum)
                writeStateLock.unlock()
            } else {
                return nil
            }
            let target = Self.ddcTarget(level: level, maximum: maximum)
            guard valid(), send(service, value: target, stillValid: valid) else { return nil }
            if verifyReadback {
                usleep(70_000)
                guard valid(), let value = read(service), valid() else { return nil }
                return Double(value.current) / Double(value.maximum)
            }
            return Double(target) / Double(maximum)
        case nil: return nil
        }
    }
}

/*
MIT License

Copyright (c) 2021 Istvan T.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

*/
