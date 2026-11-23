#if os(macOS)
import SwiftUI
import UThemeKit

/// Settings → General: the theme arc's hotkey and what the main hotkey opens.
@MainActor
struct ArcSettingsSection: View {
    @ObservedObject var model: AppModel
    @State private var hotkey = ""

    var body: some View {
        Section {
            LabeledContent("Open the theme arc") {
                HStack(spacing: 8) {
                    TextField("Shortcut", text: $hotkey, prompt: Text(Config.defaultArcHotkey))
                        .labelsHidden()
                        .onSubmit(save)
                        .frame(width: 150)
                    Text(HotKey.display(hotkey)).foregroundStyle(.secondary).frame(minWidth: 50, alignment: .leading)
                    Button("Save", action: save).disabled(hotkey == model.config.arcHotkey)
                }
            }
            Picker("Picker style", selection: Binding(
                get: { model.config.pickerStyle },
                set: { v in model.updateConfig { $0.pickerStyle = v } })) {
                Text("Grid").tag("grid")
                Text("Arc").tag("arc")
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Theme arc")
        } footer: {
            SettingHelp("A crescent of your themes to flick through. Hold the shortcut's modifiers and tap its key again to step, like ⌘-Tab; let go to apply. Leave empty to turn it off. Picker style Arc makes the picker shortcut open the arc too.")
        }
        .onAppear { hotkey = model.config.arcHotkey }
    }

    private func save() {
        let spec = hotkey.trimmingCharacters(in: .whitespaces)
        if !spec.isEmpty && HotKey.parse(spec) == nil {
            model.flash("“\(spec)” isn't a shortcut I understand. Try ctrl+cmd+y.")
            return
        }
        model.updateConfig { $0.arcHotkey = spec }
    }
}
#endif
