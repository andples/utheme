#if os(macOS)
import AppKit
import UThemeKit

extension AppDelegate {
    func setUpArc() {
        arc = ArcController(model: model)
        arc.openLargePreview = { [weak self] t in self?.openLargePreview(t) }
    }

    /// The main hotkey: the grid picker, or the arc with `picker_style = "arc"`.
    func mainHotkey(_ spec: String) {
        if model.config.pickerStyle == "arc" {
            closePicker(returnFocus: false)
            arc.hotkeyPressed(spec)
        } else {
            if arc.isOpen { arc.close(returnFocus: false) }
            togglePicker()
        }
    }

    func toggleArc() { arc.toggle() }
}
#endif
