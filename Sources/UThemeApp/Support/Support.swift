#if os(macOS)
import AppKit
import Carbon.HIToolbox
import ImageIO
import SwiftUI
import UThemeKit

extension Color {
    init(_ c: RGB) {
        self.init(.sRGB, red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255, opacity: 1)
    }
}

extension NSColor {
    convenience init(_ c: RGB) {
        self.init(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
    }

    var rgb: RGB? {
        guard let c = usingColorSpace(.sRGB) else { return nil }
        return RGB(unit: Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
    }
}

/// The menu bar icon: the current theme as three overlapping dots
/// (background, accent, foreground), so you can see the theme at a glance.
enum StatusIcon {
    static func image(for theme: Theme?) -> NSImage {
        let size = NSSize(width: 20, height: 16)
        guard let theme else {
            let img = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: "utheme") ?? NSImage(size: size)
            img.isTemplate = true
            return img
        }
        let p = theme.palette
        let img = NSImage(size: size, flipped: false) { _ in
            let colors = [p.background, p.accent, p.foreground]
            for (i, c) in colors.enumerated() {
                let r = NSRect(x: 1 + CGFloat(i) * 5.5, y: 3, width: 10, height: 10)
                let path = NSBezierPath(ovalIn: r)
                NSColor(c).setFill()
                path.fill()
                NSColor(white: 0.5, alpha: 0.6).setStroke()
                path.lineWidth = 0.75
                path.stroke()
            }
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = "utheme: \(theme.name)"
        return img
    }
}

/// A system-wide hotkey through Carbon's RegisterEventHotKey, which needs no
/// Accessibility permission (unlike an NSEvent global monitor).
final class HotKey {
    private var ref: EventHotKeyRef?
    private static var handler: EventHandlerRef?
    private static var actions: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private let id: UInt32

    /// `spec` is like "ctrl+cmd+t". Returns nil if it can't be parsed or registered.
    init?(_ spec: String, action: @escaping () -> Void) {
        guard let (code, mods) = HotKey.parse(spec) else { return nil }
        HotKey.installHandler()
        id = HotKey.nextID
        HotKey.nextID += 1
        let hkID = EventHotKeyID(signature: OSType(0x5554_4D45), id: id) // 'UTME'
        guard RegisterEventHotKey(code, mods, hkID, GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
        HotKey.actions[id] = action
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        HotKey.actions[id] = nil
    }

    private static func installHandler() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKey.actions[id]?() }
            return noErr
        }, 1, &type, nil, &handler)
    }

    static let keyCodes: [String: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
        "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
        "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
        "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
        "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "space": kVK_Space, "return": kVK_Return, "tab": kVK_Tab, "escape": kVK_Escape,
        "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
        "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period,
        "/": kVK_ANSI_Slash, ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal,
        "`": kVK_ANSI_Grave, "\\": kVK_ANSI_Backslash,
        "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6,
        "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12,
    ]

    static func parse(_ spec: String) -> (UInt32, UInt32)? {
        var mods: UInt32 = 0
        var key: Int?
        for raw in spec.lowercased().split(separator: "+") {
            let part = raw.trimmingCharacters(in: .whitespaces)
            switch part {
            case "ctrl", "control", "⌃": mods |= UInt32(controlKey)
            case "opt", "option", "alt", "⌥": mods |= UInt32(optionKey)
            case "cmd", "command", "⌘": mods |= UInt32(cmdKey)
            case "shift", "⇧": mods |= UInt32(shiftKey)
            default: key = layoutKeyCode(for: part) ?? keyCodes[part]
            }
        }
        guard let key, mods != 0 else { return nil }
        return (UInt32(key), mods)
    }

    /// The key that types `name` in the current keyboard layout. Carbon hotkeys match
    /// physical keys, so on Colemak, Dvorak or AZERTY "t" isn't where kVK_ANSI_T is.
    /// Only single characters are looked up; named keys (space, f1, arrows) don't move.
    static func layoutKeyCode(for name: String) -> Int? {
        guard name.count == 1, let layout = currentLayoutMap() else { return nil }
        return layout[name]
    }

    /// Character → key code for the current layout, unmodified, read with UCKeyTranslate.
    static func currentLayoutMap() -> [String: Int]? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var map: [String: Int] = [:]
        data.withUnsafeBytes { raw in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in 0..<128 {
                var dead: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var len = 0
                let err = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                         OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &len, &chars)
                guard err == noErr, len == 1 else { continue }
                let s = String(utf16CodeUnits: chars, count: len).lowercased()
                // Keep the first key for a character (the main block comes before the keypad).
                if map[s] == nil { map[s] = code }
            }
        }
        return map.isEmpty ? nil : map
    }

    /// "ctrl+cmd+t" → "⌃⌘T"
    static func display(_ spec: String) -> String {
        var out = ""
        let parts = spec.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.contains(where: { ["ctrl", "control"].contains($0) }) { out += "⌃" }
        if parts.contains(where: { ["opt", "option", "alt"].contains($0) }) { out += "⌥" }
        if parts.contains("shift") { out += "⇧" }
        if parts.contains(where: { ["cmd", "command"].contains($0) }) { out += "⌘" }
        if let k = parts.last(where: { keyCodes[$0] != nil }) { out += k.uppercased() }
        return out
    }
}

/// Small, cached thumbnails of theme backgrounds for the cards.
final class Thumbnails {
    static let shared = Thumbnails()
    private let cache = NSCache<NSURL, NSImage>()
    private let queue = DispatchQueue(label: "app.utheme.thumbs", qos: .utility)

    func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    func load(_ url: URL, maxPixel: Int = 360, done: @escaping (NSImage?) -> Void) {
        if let img = cached(url) { done(img); return }
        queue.async {
            let img = Self.thumbnail(url, maxPixel: maxPixel)
            if let img { self.cache.setObject(img, forKey: url as NSURL) }
            DispatchQueue.main.async { done(img) }
        }
    }

    static func thumbnail(_ url: URL, maxPixel: Int) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixel,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    /// RGB pixels of an image, downsampled, for "Generate from image".
    static func pixels(_ url: URL) -> [RGB] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 160,
              ] as CFDictionary) else { return [] }
        let w = cg.width, h = cg.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return stride(from: 0, to: data.count, by: 4).map { RGB(data[$0], data[$0 + 1], data[$0 + 2]) }
    }
}

/// The hue × chroma field behind the Arc-style colour pad.
enum PadImage {
    static let width = 240, height = 120
    static let maxChroma = 0.26
    static let minChroma = 0.02

    static func image(lightness: Double) -> NSImage {
        var data = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let chroma = maxChroma - (maxChroma - minChroma) * Double(y) / Double(height - 1)
            for x in 0..<width {
                let c = RGB(oklch: OKLCH(L: lightness, C: chroma, h: 360 * Double(x) / Double(width)))
                let i = (y * width + x) * 4
                data[i] = c.r; data[i + 1] = c.g; data[i + 2] = c.b
            }
        }
        let provider = CGDataProvider(data: Data(data) as CFData)!
        let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                         provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
    }
}
#endif
