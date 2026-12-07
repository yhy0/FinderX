import Darwin
import Foundation

/// Shared low-level POSIX directory entry helpers used by both `DirectorySpaceScanner`
/// and `DirectoryNameSearch`.
enum POSIXDirectoryHelpers {
    static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "kext", "plugin", "appex", "xpc",
        "xcodeproj", "xcworkspace", "playground", "photoslibrary", "fcpbundle",
        "logicx", "garageband", "rtfd", "pages", "numbers", "key", "pkg", "mpkg"
    ]

    @inline(__always)
    static func nameString(from ent: UnsafeMutablePointer<dirent>) -> String {
        withUnsafePointer(to: &ent.pointee.d_name) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.d_namlen) + 1) { cStr in
                String(cString: cStr)
            }
        }
    }

    @inline(__always)
    static func joinPath(_ dir: String, _ name: String) -> String {
        dir == "/" ? "/" + name : dir + "/" + name
    }

    @inline(__always)
    static func isPackageName(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else { return false }
        let ext = name[name.index(after: dot)...].lowercased()
        return packageExtensions.contains(ext)
    }
}
