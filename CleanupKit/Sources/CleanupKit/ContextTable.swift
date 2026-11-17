extension ContextMode {
    /// The one editable table of app bundle IDs. An entry ending in "." matches as a prefix.
    public static let bundleTable: [(bundleID: String, mode: ContextMode)] = [
        // Code editors and terminals
        ("com.apple.dt.Xcode", .code),
        ("com.microsoft.VSCode", .code),
        ("com.microsoft.VSCodeInsiders", .code),
        ("com.todesktop.230313mzl4w4u92", .code),   // Cursor
        ("com.apple.Terminal", .code),
        ("com.googlecode.iterm2", .code),
        ("dev.warp.Warp-Stable", .code),
        ("dev.zed.Zed", .code),
        ("com.jetbrains.", .code),
        ("com.mitchellh.ghostty", .code),
        ("net.kovidgoyal.kitty", .code),
        ("com.sublimetext.4", .code),

        // Writing
        ("com.apple.mail", .writing),
        ("com.apple.Notes", .writing),
        ("com.apple.iWork.Pages", .writing),
        ("com.microsoft.Word", .writing),
        ("com.microsoft.Outlook", .writing),

        // Chat
        ("com.tinyspeck.slackmacgap", .chat),
        ("com.apple.MobileSMS", .chat),
        ("net.whatsapp.WhatsApp", .chat),
        ("com.hnc.Discord", .chat),
        ("ru.keepcoder.Telegram", .chat),
    ]

    public static func mode(forBundleID bundleID: String?) -> ContextMode {
        guard let bundleID else { return .standard }
        for entry in bundleTable {
            if entry.bundleID.hasSuffix(".") ? bundleID.hasPrefix(entry.bundleID) : bundleID == entry.bundleID {
                return entry.mode
            }
        }
        return .standard
    }
}
