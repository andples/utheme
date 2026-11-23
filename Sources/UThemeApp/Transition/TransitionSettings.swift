#if os(macOS)
import SwiftUI
import UThemeKit

/// Settings → Appearance: the theme switch transition (ThemeTransition).
@MainActor
struct TransitionSettingsSection: View {
    @ObservedObject var model: AppModel
    @AppStorage(ThemeTransition.enabledKey) private var enabled = true
    @AppStorage(ThemeTransition.styleKey) private var style = TransitionStyle.swipe.rawValue

    var body: some View {
        Section {
            Toggle("Animate hotkey theme switches", isOn: $enabled)
            Picker("Style", selection: $style) {
                ForEach(TransitionStyle.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .disabled(!enabled)
            LabeledContent("See it") {
                Button("Preview Transition") { ThemeTransition.shared.preview(model: model) }
            }
        } header: {
            Text("Switch transition (experimental)")
        } footer: {
            SettingHelp("Next and previous theme (the hotkey with ] and [) show your desktop over the app you're in, swipe to the new theme's wallpaper, and bring your apps back in the new colours. With Reduce Motion it's a plain fade. Preview plays it with the next theme without switching.")
        }
    }
}
#endif
