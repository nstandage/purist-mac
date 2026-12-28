import AppKit
import Carbon.HIToolbox

/// The keyboard layout in use. Letters are on different keys in Colemak, Dvorak and others.
enum KeyLayout {
	/// What a key types without Shift or Option, in lower case, or nil for keys such as Space and ↩.
	static func character(_ code: UInt16, command: Bool = false) -> String? {
		guard !special.contains(Int(code)), let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(), let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
		let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
		var dead: UInt32 = 0, length = 0, chars = [UniChar](repeating: 0, count: 4)
		data.withUnsafeBytes { b in
			// Some layouts change while ⌘ is held.
			_ = UCKeyTranslate(b.bindMemory(to: UCKeyboardLayout.self).baseAddress!, code, UInt16(kUCKeyActionDisplay), command ? UInt32(cmdKey >> 8) : 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
		}
		let text = String(utf16CodeUnits: chars, count: length).lowercased()
		return text.isEmpty || text.unicodeScalars.contains { $0.value < 33 || $0.value == 127 || (0xF700...0xF8FF).contains($0.value) } ? nil : text
	}
	/// The key that types a character, or nil if there is none.
	static func code(_ character: String, command: Bool = false) -> UInt16? { (0..<UInt16(128)).first { Self.character($0, command: command) == character } }

	private static let special: Set<Int> = [kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab, kVK_Escape, kVK_Delete, kVK_ForwardDelete]
	/// What the codes in the source stand for.
	static let us: [Int: String] = [
		kVK_ANSI_A: "a", kVK_ANSI_B: "b", kVK_ANSI_C: "c", kVK_ANSI_D: "d", kVK_ANSI_E: "e", kVK_ANSI_F: "f", kVK_ANSI_G: "g", kVK_ANSI_H: "h", kVK_ANSI_I: "i", kVK_ANSI_J: "j", kVK_ANSI_K: "k", kVK_ANSI_L: "l", kVK_ANSI_M: "m",
		kVK_ANSI_N: "n", kVK_ANSI_O: "o", kVK_ANSI_P: "p", kVK_ANSI_Q: "q", kVK_ANSI_R: "r", kVK_ANSI_S: "s", kVK_ANSI_T: "t", kVK_ANSI_U: "u", kVK_ANSI_V: "v", kVK_ANSI_W: "w", kVK_ANSI_X: "x", kVK_ANSI_Y: "y", kVK_ANSI_Z: "z",
		kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9", kVK_ANSI_Slash: "/",
	]
}

/// A key with modifiers. Keys that type something go by what they type, so ⌘D is D in every keyboard layout.
struct Shortcut: Codable, Hashable {
	private var keyCode: UInt16
	private var character: String?
	private var modifiers: UInt

	var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers).intersection([.command, .option, .control, .shift]) }
	/// `kVK_ANSI_D` stands for the letter D, wherever it is.
	init(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) {
		character = KeyLayout.us[keyCode]
		self.keyCode = character == nil ? UInt16(keyCode) : 0
		modifiers = flags.intersection([.command, .option, .control, .shift]).rawValue
	}
	init(_ event: NSEvent) {
		character = KeyLayout.character(event.keyCode, command: event.modifierFlags.contains(.command))
		keyCode = character == nil ? event.keyCode : 0
		modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift]).rawValue
	}
	/// Where the key is now, or nil if this layout does not have it.
	var physicalKey: UInt16? { character.map { KeyLayout.code($0, command: flags.contains(.command)) } ?? keyCode }
	/// As a `kVK_` code, with `kVK_ANSI_D` for the letter D.
	var code: Int { character.map { c in KeyLayout.us.first { $0.value == c }?.key ?? -1 } ?? Int(keyCode) }

	static let commandShiftSpace = Shortcut(kVK_Space, [.command, .shift])

	/// Fit for the whole system: it must not take over a key someone types with.
	var isGlobal: Bool { !flags.isDisjoint(with: [.command, .control, .option]) || (character == nil && Self.functionKeys.contains(Int(keyCode))) }

	private static let functionKeys: Set<Int> = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]

	var label: String {
		var s = ""
		if flags.contains(.control) { s += "⌃" }
		if flags.contains(.option) { s += "⌥" }
		if flags.contains(.shift) { s += "⇧" }
		if flags.contains(.command) { s += "⌘" }
		return s + keyName
	}
	private var keyName: String {
		let named: [Int: String] = [
			kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
			kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
			kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
		]
		return character?.uppercased() ?? named[Int(keyCode)] ?? "?"
	}
}

/// Shortcuts that work in every app.
@MainActor
final class HotKeys {
	static let shared = HotKeys()
	private var actions: [UInt32: () -> Void] = [:]
	private var refs: [UInt32: EventHotKeyRef] = [:]
	private var installed = false

	/// Sets or clears a shortcut. Returns why it can't be used, or nil.
	@discardableResult
	func set(_ id: UInt32, _ shortcut: Shortcut?, _ action: @escaping () -> Void) -> String? {
		if let old = refs.removeValue(forKey: id) { UnregisterEventHotKey(old) }
		actions[id] = nil
		guard let shortcut else { return nil }
		// The macro has this one until stage 7, and it belongs to the finished app.
		if AppConfig.isDev, shortcut == .commandShiftSpace { return "The development build never takes ⌘⇧Space." }
		guard let key = shortcut.physicalKey else { return "This keyboard layout has no \(shortcut.label)." }
		install()
		var mods: UInt32 = 0
		if shortcut.flags.contains(.command) { mods |= UInt32(cmdKey) }
		if shortcut.flags.contains(.option) { mods |= UInt32(optionKey) }
		if shortcut.flags.contains(.control) { mods |= UInt32(controlKey) }
		if shortcut.flags.contains(.shift) { mods |= UInt32(shiftKey) }
		var ref: EventHotKeyRef?
		let status = RegisterEventHotKey(UInt32(key), mods, EventHotKeyID(signature: 0x5055_5253, id: id), GetApplicationEventTarget(), 0, &ref)
		guard status == noErr, let ref else { return "Another app already uses \(shortcut.label)." }
		refs[id] = ref
		actions[id] = action
		return nil
	}

	private func install() {
		guard !installed else { return }
		installed = true
		var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
		InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
			var id = EventHotKeyID()
			GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
			MainActor.assumeIsolated { HotKeys.shared.actions[id.id]?() }
			return noErr
		}, 1, &type, nil, nil)
	}
}
