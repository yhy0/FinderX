#if FINDERX_NATIVE_ACTIVITYKIT
import ActivityKit
import Foundation

/// Shared by the application and its WidgetKit extension. Do not publish
/// file names, destinations or meeting information onto lock-screen surfaces.
@available(macOS 27.3, *)
struct FinderXNativeProgressAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let percent: Int?
        let canCancel: Bool
    }
    let token: String
    let symbol: String

    var detailsURL: URL? { URL(string: "finderx://island-progress?token=\(token)") }
    var cancelURL: URL? { URL(string: "finderx://island-progress?token=\(token)&action=cancel") }
}
#endif
