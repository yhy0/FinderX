import Foundation
import XCTest
@testable import FinderX

final class LaunchAtLoginPathConflictTests: XCTestCase {
    private let developmentPath = "/Users/example/FinderX/Finder X.app"

    func testPermissionErrorsFromAnotherCopyExplainLoginItemPathConflict() throws {
        let denied = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: 256,
                              userInfo: [NSUnderlyingErrorKey: denied])
        let described = NSError(domain: "SMAppServiceErrorDomain", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Operation not permitted"])
        for error in [denied, wrapped, described] {
            let conflict = try XCTUnwrap(LaunchAtLoginManager.pathConflict(
                error: error, runningPath: developmentPath,
                loginItemExists: false, matchingInstalledApp: true))
            XCTAssertEqual(conflict.runningPath, developmentPath)
            let message = try XCTUnwrap(conflict.errorDescription)
            XCTAssertTrue(message.contains("/Applications/Finder X.app"))
            XCTAssertTrue(message.contains(developmentPath))
        }
    }

    func testExistingLoginItemConflictOnlyAppliesToDifferentCopies() {
        let error = NSError(domain: "SMAppServiceErrorDomain", code: 2,
                            userInfo: [NSLocalizedDescriptionKey: "Internal failure"])
        XCTAssertNotNil(LaunchAtLoginManager.pathConflict(
            error: error, runningPath: developmentPath,
            loginItemExists: true, matchingInstalledApp: true))
        XCTAssertNil(LaunchAtLoginManager.pathConflict(
            error: error, runningPath: developmentPath,
            loginItemExists: false, matchingInstalledApp: true))
        let denied = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        for path in ["/Applications/Finder X.app", "/Applications/Finder X.app/",
                     "/Applications/./Finder X.app"] {
            XCTAssertNil(LaunchAtLoginManager.pathConflict(
                error: denied, runningPath: path,
                loginItemExists: true, matchingInstalledApp: true))
        }
        XCTAssertNil(LaunchAtLoginManager.pathConflict(
            error: denied, runningPath: developmentPath,
            loginItemExists: false, matchingInstalledApp: false))
    }
}
