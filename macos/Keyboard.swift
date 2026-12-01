import AppKit
import Carbon.HIToolbox

struct Shortcut: Hashable {
    let code: CGKeyCode
    let modifiers: UInt64

    private static let modifierMask = CGEventFlags([.maskAlternate, .maskCommand, .maskControl, .maskShift])

    init(event: CGEvent) {
        code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        modifiers = event.flags.intersection(Self.modifierMask).rawValue
    }

    init?(_ symbol: String) {
        var parts = symbol.lowercased().components(separatedBy: "+")
        guard let key = parts.popLast(), let code = Self.keyCode(key) else { return nil }
        var flags: CGEventFlags = []
        for part in parts {
            switch part {
            case "mod1", "alt", "option": flags.insert(.maskAlternate)
            case "mod4", "super", "cmd", "command": flags.insert(.maskCommand)
            case "ctrl", "control": flags.insert(.maskControl)
            case "shift": flags.insert(.maskShift)
            default: return nil
            }
        }
        self.code = code
        modifiers = flags.rawValue
    }

    private static func keyCode(_ name: String) -> CGKeyCode? {
        let named: [String: Int] = [
            "return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab, "space": kVK_Space,
            "escape": kVK_Escape, "backspace": kVK_Delete, "delete": kVK_ForwardDelete,
            "home": kVK_Home, "end": kVK_End, "page_up": kVK_PageUp, "page_down": kVK_PageDown,
            "prior": kVK_PageUp, "next": kVK_PageDown, "left": kVK_LeftArrow,
            "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
            "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5,
            "f6": kVK_F6, "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10,
            "f11": kVK_F11, "f12": kVK_F12
        ]
        if let code = named[name] { return CGKeyCode(code) }
        let punctuation = ["minus": "-", "equal": "=", "comma": ",", "period": ".",
                           "slash": "/", "semicolon": ";", "apostrophe": "'", "grave": "`",
                           "bracketleft": "[", "bracketright": "]", "backslash": "\\",
                           "less": "<", "greater": ">"]
        let symbol = punctuation[name] ?? name
        guard symbol.count == 1 else { return nil }

        let fallback = ansiCode(symbol)
        guard CGSessionCopyCurrentDictionary() != nil,
              let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource() else { return fallback }
        let input = source.takeRetainedValue()
        guard let pointer = TISGetInputSourceProperty(input, kTISPropertyUnicodeKeyLayoutData) else { return fallback }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return fallback }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        for modifier: UInt32 in [0, UInt32(shiftKey >> 8)] {
            for key: UInt16 in 0..<128 {
                var deadKey: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 8)
                let status = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDisplay), modifier,
                                            UInt32(LMGetKbdType()), UInt32(kUCKeyTranslateNoDeadKeysMask),
                                            &deadKey, characters.count, &length, &characters)
                if status == noErr, length > 0,
                   String(utf16CodeUnits: characters, count: length).lowercased() == symbol {
                    return key
                }
            }
        }
        return fallback
    }

    private static func ansiCode(_ key: String) -> CGKeyCode? {
        let keys = "abcdefghijklmnopqrstuvwxyz0123456789-=[];\"'`\\,./"
        let codes = [
            kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F,
            kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L,
            kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
            kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
            kVK_ANSI_Y, kVK_ANSI_Z, kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3,
            kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
            kVK_ANSI_Minus, kVK_ANSI_Equal, kVK_ANSI_LeftBracket, kVK_ANSI_RightBracket,
            kVK_ANSI_Semicolon, kVK_ANSI_Quote, kVK_ANSI_Quote, kVK_ANSI_Grave,
            kVK_ANSI_Backslash, kVK_ANSI_Comma, kVK_ANSI_Period, kVK_ANSI_Slash
        ]
        guard let code = zip(keys, codes).first(where: { String($0.0) == key })?.1 else { return nil }
        return CGKeyCode(code)
    }
}
