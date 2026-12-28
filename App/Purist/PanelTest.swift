#if DEV
import AppKit
import Carbon.HIToolbox
import PuristCore

/// Drives the real quick-add panel with made-up key events, off the screen and without taking the keyboard.
/// For scripts/quick-add-test.mjs.
///   "Purist Dev" --panel <steps.json>       types into the panel, then waits for the queue to empty
///   "Purist Dev" --drain <seconds>          only sends what is waiting
@MainActor
enum PanelTest {
	static func runIfAsked() -> Bool {
		let steps = DumpMode.value("--panel"), drain = DumpMode.value("--drain")
		guard steps != nil || drain != nil else { return false }
		NSApp.setActivationPolicy(.prohibited)
		let model = AppModel.shared
		model.attention.quiet = true
		model.preparePanel()
		Task {
			await model.store.refresh()
			if let steps {
				let list = try! JSONDecoder().decode([[String]].self, from: Data(contentsOf: URL(fileURLWithPath: steps)))
				for step in list { await run(step, model.panel) }
			}
			model.outbox.run()
			let until = Date().addingTimeInterval(drain.flatMap(Double.init) ?? 20)
			while !model.outbox.waiting.isEmpty, Date() < until { try? await Task.sleep(nanoseconds: 50_000_000) }
			say(["waiting": model.outbox.waiting.map(\.title), "attention": model.outbox.attention.map { [$0.title, $0.reason ?? "", $0.isUnknown ? "unknown" : ""] }, "reason": model.outbox.lastReason])
			exit(0)
		}
		return true
	}

	private static func say(_ value: [String: Any]) {
		FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: value, options: .sortedKeys) + Data("\n".utf8))
	}

	private static func run(_ step: [String], _ panel: QuickAddPanel) async {
		let w = panel.window
		switch step[0] {
		case "type":
			if let editor = w.firstResponder as? NSTextView { for c in step[1] { editor.insertText(String(c), replacementRange: editor.selectedRange()) } }
		case "key":
			let codes = ["return": kVK_Return, "tab": kVK_Tab, "esc": kVK_Escape, "up": kVK_UpArrow, "down": kVK_DownArrow, "l": kVK_ANSI_L, "z": kVK_ANSI_Z, "space": kVK_Space, "delete": kVK_Delete]
			let chars = ["return": "\r", "tab": "\t", "esc": "\u{1b}", "up": "\u{F700}", "down": "\u{F701}", "space": " ", "delete": "\u{7f}"]
			var parts = step[1].split(separator: "+").map(String.init)
			let name = parts.removeLast()
			var mods: NSEvent.ModifierFlags = []
			for p in parts { mods.insert(["cmd": .command, "shift": .shift, "alt": .option][p]!) }
			let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
				characters: chars[name] ?? name, charactersIgnoringModifiers: chars[name] ?? name, isARepeat: false, keyCode: UInt16(codes[name]!))!
			if mods.contains(.command) { _ = w.performKeyEquivalent(with: e) } else { w.sendEvent(e) }
		case "focus": w.makeFirstResponder(panel.text)
		case "wait": try? await Task.sleep(nanoseconds: UInt64(Double(step[1])! * 1_000_000_000))
		case "say":
			let focus = (w.firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : $0 } ?? w.firstResponder as? NSView
			say(["form": panel.draft.form.text, "place": panel.draft.form.destination.name, "stack": panel.draft.stack.map(\.text), "focus": focus?.accessibilityLabel() ?? "", "message": panel.message.stringValue,
				"suggestions": panel.suggestions.items.map(\.title), "priority": panel.draft.form.priority.rawValue])
		case "picture":
			guard let view = w.contentView?.superview, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
			view.layoutSubtreeIfNeeded()
			view.cacheDisplay(in: view.bounds, to: bitmap)
			try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: step[1]))
		case "die": kill(getpid(), SIGKILL)
		case "dieWhenSending":
			while !AppModel.shared.outbox.items.contains(where: { if case .sending = $0.state { return true }; return false }) { try? await Task.sleep(nanoseconds: 200_000) }
			try? await Task.sleep(nanoseconds: UInt64((Double(step[1]) ?? 0) * 1_000_000))
			kill(getpid(), SIGKILL)
		default: fatalError("Unknown step \(step)")
		}
	}
}
#endif
