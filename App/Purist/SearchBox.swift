import AppKit

/// The search field in the toolbar, with what it finds in a list under it.
@MainActor
final class SearchBox: NSObject, NSSearchFieldDelegate {
	let item = NSSearchToolbarItem(itemIdentifier: .search)
	let suggestions = SuggestionList()
	var find: (String) -> [SuggestionList.Item] = { _ in [] }
	/// Done with it: back to the list.
	var onLeave: (() -> Void)?
	var field: NSSearchField { item.searchField }

	override init() {
		super.init()
		item.label = "Search"
		item.preferredWidthForSearchField = 220
		item.resignsFirstResponderWithCancel = false
		field.placeholderString = "Search tasks"
		field.setAccessibilityLabel("Search tasks")
		field.delegate = self
	}

	/// False when there is no room for it in the toolbar.
	func focus() -> Bool {
		guard item.isVisible, field.window != nil else { return false }
		item.beginSearchInteraction()
		return true
	}
	private func leave() {
		suggestions.close()
		field.stringValue = ""
		item.endSearchInteraction()
		onLeave?()
	}

	func controlTextDidChange(_ n: Notification) { refresh() }
	func searchFieldDidEndSearching(_ sender: NSSearchField) { suggestions.close() }
	private func refresh() {
		let typed = field.stringValue.trimmingCharacters(in: .whitespaces)
		suggestions.show(find(typed).map { found in
			.init(title: found.title, label: found.label, dimmed: found.dimmed) { [weak self] in self?.leave(); found.pick() }
		}, under: field, minWidth: 420)
	}
	func controlTextDidEndEditing(_ n: Notification) { suggestions.close() }
	func control(_ control: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
		switch s {
		case #selector(NSResponder.moveDown(_:)): if suggestions.isOpen { suggestions.move(1) } else { refresh() }
		case #selector(NSResponder.moveUp(_:)): suggestions.move(-1)
		case #selector(NSResponder.cancelOperation(_:)): leave()
		case #selector(NSResponder.insertNewline(_:)): if suggestions.isOpen { suggestions.pick() } else { refresh(); if !suggestions.isOpen { NSSound.beep() } }
		default: return false
		}
		return true
	}
}
