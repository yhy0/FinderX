import Darwin
import XCTest
@testable import FinderX

final class NetworkServerSecurityTests: XCTestCase {
    @MainActor
    private func isolatedDefaults() -> UserDefaults {
        let name = "FinderX.NetworkServerSecurityTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    @MainActor
    func testLegacyCredentialsRemovedAndNormalizedInBothLists() {
        let defaults = isolatedDefaults()
        let unsafe = "smb://example-user:example-pass@server.invalid/Share?token=example-token#example-fragment"
        let safe = "smb://server.invalid/Share"
        defaults.set([unsafe, safe, "bad://ignored"], forKey: AppStorageKeys.favoriteServerURLs)
        defaults.set([unsafe, safe], forKey: AppStorageKeys.recentServerURLs)
        let service = NetworkServerService(defaults: defaults, mounter: { _, _ in
            XCTFail("Migration must not mount")
            return .init(status: 1, cancel: nil)
        })
        XCTAssertEqual(service.favoriteServers, [safe])
        XCTAssertEqual(service.recentServers, [safe])
        XCTAssertEqual(defaults.stringArray(forKey: AppStorageKeys.favoriteServerURLs), [safe])
        XCTAssertEqual(defaults.stringArray(forKey: AppStorageKeys.recentServerURLs), [safe])
        service.addFavorite("user%40mail:p%40ss@other.invalid/Other")
        XCTAssertEqual(service.favoriteServers.last, "smb://other.invalid/Other")
    }

    @MainActor
    func testSupersededMountCannotOpenOrRecordOldVolumeAndNativeReceivesOriginalURL() {
        let defaults = isolatedDefaults()
        var requests: [URL] = []
        var callbacks: [@MainActor (Int32, [String]) -> Void] = []
        var cancellations = 0
        let service = NetworkServerService(defaults: defaults, mounter: { url, callback in
            requests.append(url)
            callbacks.append(callback)
            return .init(status: 0, cancel: { cancellations += 1 })
        })
        var oldCompleted = false
        var mounted: [URL] = []
        service.mount(rawAddress: "smb://user:pass@first.invalid/share") { _ in oldCompleted = true }
        service.mount(rawAddress: "smb://new:secret@second.invalid/share") {
            if case .mounted(let urls) = $0 { mounted = urls }
        }
        XCTAssertEqual(requests.first?.user, "user")
        XCTAssertEqual(requests.first?.password, "pass")
        XCTAssertEqual(cancellations, 1)
        callbacks[0](0, ["/Volumes/old"])
        XCTAssertTrue(service.isMounting)
        XCTAssertFalse(oldCompleted)
        XCTAssertTrue(service.recentServers.isEmpty)
        callbacks[1](0, ["/Volumes/new"])
        XCTAssertFalse(service.isMounting)
        XCTAssertEqual(mounted.map(\.path), ["/Volumes/new"])
        XCTAssertEqual(service.recentServers, ["smb://second.invalid/share"])
        callbacks[1](0, ["/Volumes/duplicate"])
        XCTAssertEqual(mounted.map(\.path), ["/Volumes/new"])
    }

    @MainActor
    func testSynchronousCompletionCannotLeaveStaleHandleOrCancelReentrantRequest() {
        let defaults = isolatedDefaults()
        var cancellations: [String] = []
        var secondCallback: (@MainActor (Int32, [String]) -> Void)?
        let service = NetworkServerService(defaults: defaults, mounter: { url, callback in
            let host = url.host!
            if host == "first.invalid" { callback(0, ["/Volumes/first"]) }
            else { secondCallback = callback }
            return .init(status: 0, cancel: { cancellations.append(host) })
        })
        service.mount(rawAddress: "first.invalid/share") { result in
            if case .mounted = result {
                service.mount(rawAddress: "second.invalid/share") { _ in }
            }
        }
        XCTAssertTrue(service.isMounting)
        XCTAssertTrue(cancellations.isEmpty)
        service.cancelActiveMount()
        XCTAssertEqual(cancellations, ["second.invalid"])
        XCTAssertFalse(service.isMounting)
        secondCallback?(0, ["/Volumes/stale"])
        XCTAssertEqual(service.recentServers, ["smb://first.invalid/share"])
    }

    @MainActor
    func testImmediateFailureAndLateCallbackAreReportedOnlyOnce() {
        let defaults = isolatedDefaults()
        var callback: (@MainActor (Int32, [String]) -> Void)?
        let service = NetworkServerService(defaults: defaults, mounter: { _, done in
            callback = done
            return .init(status: EACCES, cancel: nil)
        })
        var messages: [String] = []
        service.mount(rawAddress: "smb://user:secret@server.invalid/share") {
            if case .failed(let message) = $0 { messages.append(message) }
        }
        callback?(0, ["/Volumes/late"])
        XCTAssertEqual(messages.count, 1)
        XCTAssertFalse(messages.first?.contains("secret") ?? true)
        XCTAssertFalse(service.isMounting)
        XCTAssertTrue(service.recentServers.isEmpty)
    }
}
