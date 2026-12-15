import Foundation

/// Reading the desktop picture. macOS only names a file when the wallpaper is one: for a
/// dynamic one (an aerial, the Sonoma/Sequoia/Tahoe landscapes, a colour)
/// `NSWorkspace.desktopImageURL` answers with the placeholder below, a picture of something
/// that isn't on screen, and System Events with the text "missing value". Everything that
/// reads the desktop picture goes through `known`, so neither is taken for the real thing.
public enum DesktopPicture {
    public static let placeholder = "/System/Library/CoreServices/DefaultDesktop.heic"

    /// `path` if it names a real picture, nil when macOS doesn't say what's on the desktop.
    /// Symlinks are followed on both sides: the placeholder is itself a link.
    public static func known(_ path: String?, placeholder: String = placeholder) -> String? {
        guard let p = path?.trimmingCharacters(in: .whitespacesAndNewlines), p.hasPrefix("/") else { return nil }
        func real(_ s: String) -> String { URL(fileURLWithPath: s).resolvingSymlinksInPath().standardizedFileURL.path }
        return p == placeholder || real(p) == real(placeholder) ? nil : p
    }

    public static func known(_ url: URL?) -> URL? { known(url?.path) == nil ? nil : url }

    /// Why "use my wallpaper" has nothing to use.
    public static let unknownMessage = "macOS doesn't say which picture is on the desktop (dynamic, aerial and colour wallpapers have no file to read); choose a picture file instead"

    /// Said before and after the wallpaper integration replaces a wallpaper it can't read.
    public static let cantRestoreMessage = "your current wallpaper is dynamic (or otherwise not a picture file), so utheme can't put it back later: choose it again in System Settings → Wallpaper"
}
