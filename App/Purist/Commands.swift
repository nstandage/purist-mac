import AppKit
import Carbon.HIToolbox
import PuristCore

/// Everything a key can do in the main window. The one table of shortcuts.
enum Command: String, CaseIterable {
	case newBelow, newAbove, newTask, editTitle, editNote
	case complete, skip, cancel, delete, flag, priority
	case due, start, scheduled, recurrence
	case move, goToProject, openInObsidian
	case close, open, cleanUp, back, nextArea
	case inbox, upcoming, favorite3, favorite4, favorite5, favorite6, favorite7, favorite8, favorite9
	case jump, search, processInbox, inspector, undo

	var title: String {
		switch self {
		case .newBelow: "New task or project below"
		case .newAbove: "New task or project above"
		case .newTask: "New Task"
		case .editTitle: "Edit Title or Rename"
		case .editNote: "Edit Note"
		case .complete: "Complete or Reopen"
		case .skip: "Skip This Time"
		case .cancel: "Cancel Task"
		case .delete: "Delete"
		case .flag: "Flag"
		case .priority: "Priority…"
		case .due: "Due Date"
		case .start: "Start Date"
		case .scheduled: "Scheduled Date"
		case .recurrence: "Repeat"
		case .move: "Move to Project…"
		case .goToProject: "Go to Project"
		case .openInObsidian: "Open in Obsidian"
		case .close: "Close triangle"
		case .open: "Open triangle"
		case .cleanUp: "Clean Up"
		case .back: "Back to the list, then the sidebar"
		case .nextArea: "Next area"
		case .inbox: "Inbox"
		case .upcoming: "Upcoming"
		case .favorite3, .favorite4, .favorite5, .favorite6, .favorite7, .favorite8, .favorite9: "Favorite \(favorite! + 1)"
		case .jump: "Jump to…"
		case .search: "Search Tasks…"
		case .processInbox: "Process Inbox"
		case .inspector: "Show or Hide Inspector"
		case .undo: "Undo"
		}
	}
	/// Which favorite, counted from 0.
	var favorite: Int? { rawValue.hasPrefix("favorite") ? Int(rawValue.dropFirst(8))! - 3 : nil }

	/// Also acts while a field has the keyboard.
	var whileTyping: Bool { [.cleanUp, .jump, .inspector].contains(self) || self == .newTask }

	var standard: [Shortcut] {
		func k(_ code: Int, _ flags: NSEvent.ModifierFlags = []) -> Shortcut { Shortcut(code, flags) }
		return switch self {
		case .newBelow: [k(kVK_Return), k(kVK_Return, .option)]
		case .newAbove: [k(kVK_Return, .shift)]
		case .newTask: [k(kVK_ANSI_C), k(kVK_ANSI_N, .command)]
		case .editTitle: [k(kVK_ANSI_E), k(kVK_Return, .command)]
		case .editNote: [k(kVK_ANSI_E, .shift)]
		case .complete: [k(kVK_Space)]
		case .skip: [k(kVK_ANSI_X, .shift)]
		case .cancel: [k(kVK_ANSI_X)]
		case .delete: [k(kVK_Delete, .command)]
		case .flag: [k(kVK_ANSI_F)]
		case .priority: [k(kVK_ANSI_F, .shift)]
		case .due: [k(kVK_ANSI_D)]
		case .start: [k(kVK_ANSI_S)]
		case .scheduled: [k(kVK_ANSI_S, .shift)]
		case .recurrence: [k(kVK_ANSI_R)]
		case .move: [k(kVK_ANSI_M)]
		case .goToProject: [k(kVK_ANSI_A)]
		case .openInObsidian: [k(kVK_ANSI_A, .shift)]
		case .close: [k(kVK_LeftArrow)]
		case .open: [k(kVK_RightArrow)]
		case .cleanUp: [k(kVK_ANSI_K, .command)]
		case .back: [k(kVK_Escape)]
		case .nextArea: [k(kVK_Tab)]
		case .inbox: [k(kVK_ANSI_1)]
		case .upcoming: [k(kVK_ANSI_2)]
		case .favorite3: [k(kVK_ANSI_3)]
		case .favorite4: [k(kVK_ANSI_4)]
		case .favorite5: [k(kVK_ANSI_5)]
		case .favorite6: [k(kVK_ANSI_6)]
		case .favorite7: [k(kVK_ANSI_7)]
		case .favorite8: [k(kVK_ANSI_8)]
		case .favorite9: [k(kVK_ANSI_9)]
		case .jump: [k(kVK_ANSI_O, .command)]
		case .search: [k(kVK_ANSI_Slash)]
		case .processInbox: [k(kVK_ANSI_Z)]
		case .inspector: [k(kVK_ANSI_I, [.command, .option])]
		case .undo: [k(kVK_ANSI_Z, .command)]
		}
	}
	/// Needs a task.
	var isForTasks: Bool { [.complete, .skip, .cancel, .delete, .flag, .priority, .due, .start, .scheduled, .recurrence, .move, .goToProject, .openInObsidian, .editTitle, .editNote].contains(self) }
}

extension Preferences {
	func shortcuts(_ c: Command) -> [Shortcut] { keys[c.rawValue] ?? c.standard }
	func command(for s: Shortcut, among: [Command] = Command.allCases) -> Command? { among.first { shortcuts($0).contains(s) } }
	/// Process Inbox has its own window, so its keys may be the same as the main window's.
	func shortcuts(_ a: ProcessAction) -> [Shortcut] { keys["process.\(a.rawValue)"] ?? a.standard }
	func processAction(for s: Shortcut) -> ProcessAction? { ProcessAction.allCases.first { shortcuts($0).contains(s) } }
	/// Keys used for more than one thing in the same window, with what for.
	var conflicts: [(key: Shortcut, titles: [String])] {
		func shared(_ all: [(String, [Shortcut])]) -> [(key: Shortcut, titles: [String])] {
			var used: [Shortcut: [String]] = [:]
			for (title, keys) in all { for k in keys { used[k, default: []].append(title) } }
			return used.filter { $0.value.count > 1 }.map { (key: $0.key, titles: $0.value) }.sorted { $0.key.label < $1.key.label }
		}
		return shared(Command.allCases.map { ($0.title, shortcuts($0)) }) + shared(ProcessAction.allCases.map { ($0.title, shortcuts($0)) })
	}
}
