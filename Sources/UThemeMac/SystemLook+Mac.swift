import Foundation
import UThemeCore

extension SystemLook {
    /// Whether a theme asks for dark mode (`[macos] appearance`, else its palette's mode).
    public static func isDark(_ theme: Theme) -> Bool {
        (theme.meta.appearance ?? theme.palette.mode) != "light"
    }

    /// The look a switch to `theme` leaves macOS in, given which system integrations take
    /// part in it (`changing`: ids of integrations planned with at least one change).
    public static func expected(for theme: Theme, changing: Set<String>) -> SystemLook {
        var look = SystemLook()
        if changing.contains("macos-appearance") { look.dark = isDark(theme) }
        if changing.contains("macos-accent") {
            let chosen = MacSystem.accent(for: theme.palette, override: theme.meta.accent)
            let v = MacSystem.accentColors(chosen.name)
            look.accent = .init(name: chosen.name, value: chosen.value, light: v.light, dark: v.dark)
        }
        return look
    }
}
