#if os(macOS)
import SwiftUI
import UThemeKit

/// The macOS menu bar in the theme's appearance (light or dark): the Apple menu, the front
/// app and its menus, then status items and the clock.
struct MenuBarStrip: View {
    let light: Bool
    let app: String
    let menus: [String]

    var body: some View {
        let chrome = MacChrome(light: light)
        HStack(spacing: 0) {
            Image(systemName: "apple.logo").font(.system(size: 14, weight: .medium)).frame(width: 34)
            Text(app).font(.system(size: 13, weight: .bold)).padding(.horizontal, 10)
            ForEach(menus, id: \.self) { m in
                Text(m).font(.system(size: 13)).padding(.horizontal, 10)
            }
            Spacer()
            HStack(spacing: 18) {
                Image(systemName: "battery.75percent").font(.system(size: 15))
                Image(systemName: "wifi").font(.system(size: 13, weight: .semibold))
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold))
                Image(systemName: "switch.2").font(.system(size: 13, weight: .semibold))
                Text("Fri 20 Nov  3:42 PM").font(.system(size: 13))
            }
            .padding(.trailing, 14)
        }
        .padding(.leading, 6)
        .foregroundStyle(chrome.menuBarText)
        .frame(height: 30)
        .frame(maxWidth: .infinity)
        .background(chrome.menuBar)
    }
}
#endif
