import Foundation

struct KeyStroke {
    let code: UInt16
    let down: Bool
    let source: Source

    enum Source { case desktop, preview }
}

struct KeyCaption: Equatable {
    var modifiers = ""
    var main = ""

    var isEmpty: Bool { main.isEmpty && modifiers.isEmpty }
    var spoken: String { [modifiers, main].filter { !$0.isEmpty }.joined(separator: " + ") }
}

enum MacKeys {
    static let escape: UInt16 = 0x35
    static let a: UInt16 = 0x00
    static let s: UInt16 = 0x01
    static let one: UInt16 = 0x12
    static let leftShift: UInt16 = 0x38
    static let capsLock: UInt16 = 0x39

    // Quartz virtual key codes refer to ANSI physical positions.
    static let letters: [UInt16: String] = [
        0x00:"A", 0x01:"S", 0x02:"D", 0x03:"F", 0x04:"H", 0x05:"G", 0x06:"Z", 0x07:"X",
        0x08:"C", 0x09:"V", 0x0B:"B", 0x0C:"Q", 0x0D:"W", 0x0E:"E", 0x0F:"R",
        0x10:"Y", 0x11:"T", 0x1F:"O", 0x20:"U", 0x22:"I", 0x23:"P", 0x25:"L",
        0x26:"J", 0x28:"K", 0x2D:"N", 0x2E:"M"
    ]
    static let other: [UInt16: String] = [
        0x12:"1", 0x13:"2", 0x14:"3", 0x15:"4", 0x16:"6", 0x17:"5", 0x18:"=", 0x19:"9",
        0x1A:"7", 0x1B:"−", 0x1C:"8", 0x1D:"0", 0x1E:"]", 0x21:"[", 0x24:"↵", 0x27:"'",
        0x29:";", 0x2A:"\\", 0x2B:",", 0x2C:"/", 0x2F:".", 0x30:"⇥", 0x31:"空格", 0x32:"`",
        0x33:"⌫", 0x35:"Esc", capsLock:"⇪", 0x3F:"Fn", 0x41:".", 0x43:"×", 0x45:"+",
        0x47:"清除", 0x4B:"÷", 0x4C:"↵", 0x4E:"−", 0x51:"=", 0x52:"0", 0x53:"1", 0x54:"2",
        0x55:"3", 0x56:"4", 0x57:"5", 0x58:"6", 0x59:"7", 0x5B:"8", 0x5C:"9",
        0x7A:"F1", 0x78:"F2", 0x63:"F3", 0x76:"F4", 0x60:"F5", 0x61:"F6", 0x62:"F7",
        0x64:"F8", 0x65:"F9", 0x6D:"F10", 0x67:"F11", 0x6F:"F12", 0x69:"F13", 0x6B:"F14",
        0x71:"F15", 0x6A:"F16", 0x40:"F17", 0x4F:"F18", 0x50:"F19", 0x5A:"F20",
        0x73:"Home", 0x74:"PgUp", 0x75:"⌦", 0x77:"End", 0x79:"PgDn",
        0x7B:"←", 0x7C:"→", 0x7D:"↓", 0x7E:"↑"
    ]
    static let modifiers: [UInt16: (mark: String, sideMask: UInt64, groupMask: UInt64)] = [
        0x36:("⌘", 0x10, 1 << 20), 0x37:("⌘", 0x08, 1 << 20),
        0x38:("⇧", 0x02, 1 << 17), 0x3C:("⇧", 0x04, 1 << 17),
        0x3A:("⌥", 0x20, 1 << 19), 0x3D:("⌥", 0x40, 1 << 19),
        0x3B:("⌃", 0x01, 1 << 18), 0x3E:("⌃", 0x2000, 1 << 18)
    ]

    static func label(_ code: UInt16) -> String? { letters[code] ?? other[code] }
    static func supports(_ code: UInt16) -> Bool { modifiers[code] != nil || label(code) != nil }
    static func isTypingKey(_ code: UInt16) -> Bool { code != capsLock && label(code) != nil }
}

struct ModifierState {
    private var down: Set<UInt16> = []

    mutating func update(_ code: UInt16, flags: UInt64) -> Bool? {
        if code == MacKeys.capsLock { return flags & (1 << 16) != 0 }
        if code == 0x3F { return flags & (1 << 23) != 0 }
        guard let key = MacKeys.modifiers[code] else { return nil }
        let sides = MacKeys.modifiers.values
            .filter { $0.groupMask == key.groupMask }
            .reduce(UInt64(0)) { $0 | $1.sideMask }
        let isDown: Bool
        if flags & key.groupMask == 0 {
            isDown = false
        } else if flags & sides != 0 {
            isDown = flags & key.sideMask != 0
        } else {
            isDown = !down.contains(code)
        }
        if isDown { down.insert(code) } else { down.remove(code) }
        return isDown
    }
}

struct PressedKeys {
    private var held: [UInt16] = []
    var isEmpty: Bool { held.isEmpty }
    var holdsTypingKey: Bool { held.contains(where: MacKeys.isTypingKey) }

    var caption: KeyCaption {
        let activeModifiers = Set(held.compactMap { MacKeys.modifiers[$0]?.mark })
        let modifiers = ["⌃", "⌥", "⇧", "⌘"].filter(activeModifiers.contains).joined(separator: " ")
        return KeyCaption(modifiers: modifiers, main: held.reversed().compactMap(MacKeys.label).first ?? "")
    }

    mutating func update(_ key: KeyStroke) -> Bool {
        guard MacKeys.supports(key.code) else { return false }
        if key.down {
            guard !held.contains(key.code) else { return false }
            held.append(key.code)
            return true
        }
        guard let index = held.firstIndex(of: key.code) else { return false }
        held.remove(at: index)
        return true
    }

    mutating func clear() { held.removeAll(keepingCapacity: true) }
}
