import Darwin
import Foundation
import XCTest
@testable import FinderX

final class FanHelperAuthorizationTests: XCTestCase {
    func testOnlyAuthenticatedCurrentProtocolAccepted() {
        XCTAssertFalse(FanHelperAuthorizationPolicy.acceptsProtocol("4"))
        XCTAssertFalse(FanHelperAuthorizationPolicy.acceptsProtocol("5\n"))
        XCTAssertFalse(FanHelperAuthorizationPolicy.acceptsProtocol("6 bogus"))
        XCTAssertFalse(FanHelperAuthorizationPolicy.acceptsProtocol("7"))
        XCTAssertTrue(FanHelperAuthorizationPolicy.acceptsProtocol("6\n"))
    }

    func testBinaryTrustRequiresRegularRootOwnedNonWritableUnlinkedFile() {
        var st = stat()
        st.st_uid = 0
        st.st_mode = mode_t(S_IFREG | 0o4755)
        st.st_nlink = 1
        XCTAssertTrue(FanHelperAuthorizationPolicy.trustedBinaryStat(st))
        st.st_mode = mode_t(S_IFREG | 0o4775)
        XCTAssertFalse(FanHelperAuthorizationPolicy.trustedBinaryStat(st))
        st.st_mode = mode_t(S_IFLNK | 0o4755)
        XCTAssertFalse(FanHelperAuthorizationPolicy.trustedBinaryStat(st))
        st.st_mode = mode_t(S_IFREG | 0o4755)
        st.st_uid = 501
        XCTAssertFalse(FanHelperAuthorizationPolicy.trustedBinaryStat(st))
        st.st_uid = 0
        st.st_nlink = 2
        XCTAssertFalse(FanHelperAuthorizationPolicy.trustedBinaryStat(st))
    }

    func testInstallerStagesDigestPolicyAndRevokesLegacyBeforePublishing() throws {
        // Inspect the generated command only; never run it or invoke SMC.
        let identity = FanHelperAuthorizationPolicy.InstallationIdentity(uid: 501, requirementHex: "aabb",
                                                                         helperSHA256: String(repeating: "a", count: 64))
        let cmd = FanHelperAuthorizationPolicy.installCommand(helper: URL(fileURLWithPath: "/tmp/a'b"), identity: identity)
        XCTAssertTrue(cmd.contains("FinderXFanHelper.authorization"))
        XCTAssertTrue(cmd.contains("/usr/bin/shasum -a 256"))
        XCTAssertTrue(cmd.contains("/bin/chmod 600"))
        XCTAssertTrue(cmd.contains("'/tmp/a'\\''b'"))
        let revoke = try XCTUnwrap(cmd.range(of: "/bin/chmod u-s"))
        let publish = try XCTUnwrap(cmd.range(of: "/bin/mv -f"))
        XCTAssertLessThan(revoke.lowerBound, publish.lowerBound)
    }
}
