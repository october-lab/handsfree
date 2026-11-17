import AppKit
import CleanupKit

struct AppContext {
    var appName: String?
    var bundleID: String?
    var mode: ContextMode
}

/// Looks at the frontmost app to pick the cleanup mode. The bundle ID table lives in CleanupKit.
enum ContextProvider {
    static func current() -> AppContext {
        let app = NSWorkspace.shared.frontmostApplication
        let bundleID = app?.bundleIdentifier
        return AppContext(
            appName: app?.localizedName,
            bundleID: bundleID,
            mode: ContextMode.mode(forBundleID: bundleID)
        )
    }
}
