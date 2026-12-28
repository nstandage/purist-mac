import AppKit
import Carbon.HIToolbox

/// A key with modifiers.
struct Shortcut: Codable, Hashable {
	var keyCode: UInt16
	var modifiers: UInt

	var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers).intersection([.command, .option, .control, .shift]) }
	init(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) {
		self.keyCode = UInt16(keyCode)
		modifiers = flags.intersection([.command, .option, .control, .shift]).rawValue
	}
	init(_ event: NSEvent) { self.init(Int(event.keyCode), event.modifierFlags) }

	static let commandShiftSpace = Shortcut(kVK_Space, [.command, .shift])

	/// Fit for the whole system: it must not take over a key someone types with.
	var isGlobal: Bool { !flags.isDisjoint(with: [.command, .control, .option]) || (kVK_F1...kVK_F20).contains(Int(keyCode)) }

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
		if let n = named[Int(keyCode)] { return n }
		guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(), let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
		let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
		var dead: UInt32 = 0, length = 0, chars = [UniChar](repeating: 0, count: 4)
		data.withUnsafeBytes { b in
			_ = UCKeyTranslate(b.bindMemory(to: UCKeyboardLayout.self).baseAddress!, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
		}
		return String(utf16CodeUnits: chars, count: length).uppercased()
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
		install()
		var mods: UInt32 = 0
		if shortcut.flags.contains(.command) { mods |= UInt32(cmdKey) }
		if shortcut.flags.contains(.option) { mods |= UInt32(optionKey) }
		if shortcut.flags.contains(.control) { mods |= UInt32(controlKey) }
		if shortcut.flags.contains(.shift) { mods |= UInt32(shiftKey) }
		var ref: EventHotKeyRef?
		let status = RegisterEventHotKey(UInt32(shortcut.keyCode), mods, EventHotKeyID(signature: 0x5055_5253, id: id), GetApplicationEventTarget(), 0, &ref)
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
