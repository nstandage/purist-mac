import AppKit
import PuristCore

final class TaskTable: NSTableView {
	var onKey: ((NSEvent) -> Bool)?
	var makeMenu: ((Int) -> NSMenu?)?
	/// A click where there is no task. Not on something in a row, such as a due project's name.
	var onEmptyClick: (() -> Void)?
	var isTask: ((Int) -> Bool)?
	override func mouseDown(with event: NSEvent) {
		let at = row(at: convert(event.locationInWindow, from: nil))
		super.mouseDown(with: event)
		if at < 0 || isTask?(at) == false, event.modifierFlags.isDisjoint(with: [.command, .shift]) { onEmptyClick?() }
	}
	/// It got or lost the keyboard.
	var onFocus: (() -> Void)?
	override func becomeFirstResponder() -> Bool { defer { DispatchQueue.main.async { [weak self] in self?.onFocus?() } }; return super.becomeFirstResponder() }
	override func resignFirstResponder() -> Bool { defer { DispatchQueue.main.async { [weak self] in self?.onFocus?() } }; return super.resignFirstResponder() }
	/// A table keeps clicks on plain text to itself. Those on a link go to the link, and all others still select, drag and edit.
	override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
		if let label = responder as? LinkLabel, let event, event.type == .leftMouseDown, event.clickCount == 1,
			event.modifierFlags.isDisjoint(with: [.command, .shift, .control]), label.link(at: event) != nil { return true }
		return super.validateProposedFirstResponder(responder, for: event)
	}
	override func keyDown(with event: NSEvent) { if onKey?(event) != true { super.keyDown(with: event) } }
	override func menu(for event: NSEvent) -> NSMenu? {
		let at = row(at: convert(event.locationInWindow, from: nil))
		return at < 0 ? nil : makeMenu?(at)
	}
}

/// The task list. Changes only the rows that changed, so scrolling, the selection and editing are undisturbed.
@MainActor
final class ListController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, TaskCellOwner {
	let table = TaskTable()
	private let empty = NSTextField(wrappingLabelWithString: "")
	private let scroll = NSScrollView()
	private(set) var content = ListContent(route: .inbox, title: "", empty: "")
	private var today = Day.today()
	var onToggleOpen: ((RowID) -> Void)?
	var onToggleProject: ((String) -> Void)?
	var onGo: ((Route) -> Void)?
	var onSelect: (() -> Void)?
	/// ↑ went past the first task of a project.
	var onTitle: (() -> Void)?
	var onToggleDone: ((RowID) -> Void)?
	var onEditTitle: ((TaskID, String) -> Void)?
	/// The text of a new task, or nil when it was given up.
	var onDraft: ((NewRow, String?) -> Void)?
	var onDrop: (([TaskID], Spot) -> Void)?
	var makeMenu: (() -> NSMenu?)?
	private var journal: Journal { AppModel.shared.journal }

	override func loadView() {
		let column = NSTableColumn(identifier: .init("main"))
		column.resizingMask = .autoresizingMask
		table.addTableColumn(column)
		table.headerView = nil
		table.style = .inset
		table.usesAutomaticRowHeights = true
		table.rowHeight = 28
		table.intercellSpacing = NSSize(width: 0, height: 0)
		table.allowsMultipleSelection = true
		table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
		table.dataSource = self
		table.delegate = self
		table.target = self
		table.doubleAction = #selector(doubleClicked)
		table.registerForDraggedTypes([.puristTasks])
		table.setDraggingSourceOperationMask(.move, forLocal: true)
		table.onKey = { [weak self] e in
			// ↑ and ↓ start from an end when nothing is selected, and never stop at a heading.
			guard let self, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty, e.keyCode == 125 || e.keyCode == 126 else { return false }
			let down = e.keyCode == 125, can = content.items.indices.filter { self.content.items[$0].row != nil }
			let now = table.selectedRowIndexes
			// A project's name is above its first task. It comes before it.
			if case .project = content.route, !down {
				guard let first = now.first else { onTitle?(); return true }
				if !can.contains(where: { $0 < first }) {
					onTitle?()
					table.scroll(NSPoint(x: 0, y: -table.enclosingScrollView!.contentInsets.top))
					return true
				}
			}
			guard let next = down ? now.last.map({ n in can.first { $0 > n } ?? n }) ?? can.first : now.first.map({ n in can.last { $0 < n } ?? n }) ?? can.last else { return true }
			table.selectRowIndexes([next], byExtendingSelection: false)
			table.scrollRowToVisible(next)
			return true
		}
		table.isTask = { [weak self] row in self?.content.items.indices.contains(row) == true && self?.content.items[row].row != nil }
		table.makeMenu = { [weak self] row in
			guard let self, content.items.indices.contains(row), content.items[row].row != nil else { return nil }
			if !table.selectedRowIndexes.contains(row) { table.selectRowIndexes([row], byExtendingSelection: false) }
			return makeMenu?()
		}
		table.setAccessibilityLabel("Tasks")
		scroll.documentView = table
		scroll.hasVerticalScroller = true
		scroll.translatesAutoresizingMaskIntoConstraints = false
		empty.alignment = .center
		empty.textColor = .secondaryLabelColor
		empty.isSelectable = true
		empty.translatesAutoresizingMaskIntoConstraints = false
		let root = NSView()
		root.addSubview(scroll)
		root.addSubview(empty)
		NSLayoutConstraint.activate([
			scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
			scroll.topAnchor.constraint(equalTo: root.topAnchor), scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
			empty.centerXAnchor.constraint(equalTo: root.centerXAnchor), empty.centerYAnchor.constraint(equalTo: root.centerYAnchor),
			empty.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -60),
		])
		view = root
	}

	func show(_ new: ListContent, today: String) {
		let old = content
		let newDay = today != self.today
		self.today = today
		content = new
		empty.stringValue = new.error ?? new.empty
		empty.isHidden = new.error == nil && !new.items.isEmpty
		if old.route != new.route {
			table.reloadData()
			table.deselectAll(nil)
			table.scrollRowToVisible(0)
			return
		}
		guard old.items != new.items || newDay else { return }
		let selected = selection
		let before = old.items.map(\.id), after = new.items.map(\.id)
		if before != after {
			table.beginUpdates()
			for change in after.difference(from: before) {
				switch change {
				case .remove(let i, _, _): table.removeRows(at: [i], withAnimation: [])
				case .insert(let i, _, _): table.insertRows(at: [i], withAnimation: [])
				}
			}
			table.endUpdates()
		}
		// Rows that stayed, but read differently now.
		let was = Dictionary(zip(before, old.items)) { a, _ in a }
		var changed = IndexSet()
		for (i, item) in new.items.enumerated() where newDay || (was[after[i]] != nil && was[after[i]] != item) {
			if let cell = table.view(atColumn: 0, row: i, makeIfNecessary: false) { configure(cell, item); changed.insert(i) }
		}
		if !changed.isEmpty { table.noteHeightOfRows(withIndexesChanged: changed) }
		if selection != selected { select(selected, scroll: false) }
	}

	// MARK: Selection

	var selection: [RowID] { table.selectedRowIndexes.compactMap { $0 < content.items.count ? content.items[$0].row?.id : nil } }
	var selectedRows: [ListRow] { table.selectedRowIndexes.compactMap { $0 < content.items.count ? content.items[$0].row : nil } }

	func select(_ ids: [RowID], scroll: Bool = true) {
		let wanted = Set(ids)
		let rows = IndexSet(content.items.indices.filter { content.items[$0].row.map { wanted.contains($0.id) } ?? false })
		table.selectRowIndexes(rows, byExtendingSelection: false)
		if scroll, let first = rows.first { table.scrollRowToVisible(first) }
	}

	/// Opens or closes the triangles of the selected rows, or of the project due that is just above.
	func setOpen(_ open: Bool) { for r in selectedRows where r.canOpen && r.open != open { onToggleOpen?(r.id) } }

	/// Puts the cursor in the new task's row.
	func focusDraft() {
		guard let i = content.items.firstIndex(where: { if case .draft = $0 { return true }; return false }) else { return }
		table.scrollRowToVisible(i)
		table.deselectAll(nil)
		if let cell = table.view(atColumn: 0, row: i, makeIfNecessary: true) as? DraftCell { view.window?.makeFirstResponder(cell.field) }
	}

	/// Edits a title in its row, with all of it selected.
	func editTitle(_ id: RowID) {
		guard let i = content.items.firstIndex(where: { $0.row?.id == id }), let task = content.items[i].row?.task else { return }
		table.scrollRowToVisible(i)
		guard let cell = table.view(atColumn: 0, row: i, makeIfNecessary: true) as? TaskCell else { return }
		let field = InlineField(task.text)
		field.setAccessibilityLabel("Title")
		func done() {
			let hadFocus = view.window?.firstResponder === field.currentEditor() || view.window?.firstResponder === view.window
			cell.stopEditing()
			if hadFocus { view.window?.makeFirstResponder(table) }
			if let row = content.items.firstIndex(where: { $0.row?.id == id }) { table.noteHeightOfRows(withIndexesChanged: [row]) }
		}
		field.onTyped = { [journal] in journal.set("title", .init(title: "Title of “\(task.text)”", text: $0)) }
		field.onCommit = { [weak self] text in
			done()
			let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
			if !text.isEmpty, text != task.text { self?.onEditTitle?(id.task, text) }
			self?.journal.set("title", nil)
		}
		field.onCancel = { [journal] in done(); journal.set("title", nil) }
		cell.edit(field)
		table.noteHeightOfRows(withIndexesChanged: [i])
		view.window?.makeFirstResponder(field)
		field.currentEditor()?.selectAll(nil)
	}
	@objc private func doubleClicked() {
		guard table.clickedRow >= 0, let row = content.items[table.clickedRow].row, row.standing != .completed, row.standing != .cancelled else { return }
		editTitle(row.id)
	}

	// MARK: Dragging

	func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
		guard let r = content.items[row].row, r.standing == .listed || r.standing == .left else { return nil }
		let item = NSPasteboardItem()
		item.setString(String(r.id.task), forType: .puristTasks)
		return item
	}
	/// Where a drop would put tasks, or nil where the order is not the note's own.
	private func spot(_ row: Int, _ operation: NSTableView.DropOperation) -> Spot? {
		let note: String
		switch content.route {
		case .inbox: note = AppModel.shared.store.snapshot?.settings.inboxFile ?? ""
		case .project(let path): note = path
		default: return nil
		}
		func own(_ i: Int) -> ListRow? {
			guard content.items.indices.contains(i), let r = content.items[i].row, r.task.ref.path == note, r.standing == .listed else { return nil }
			return r
		}
		if operation == .on { return own(row).map { .under($0.id.task) } }
		if let next = own(row) { return .before(next.id.task) }
		// Below the last one: after it, at the outermost level.
		guard let last = own(row - 1) else { return nil }
		return .after(last.id.chain[0])
	}
	func tableView(_ t: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
		let ids = Self.tasks(info)
		switch spot(row, op) {
		case .before(let id), .after(let id): return ids == [id] ? [] : .move
		case .under(let id):
			// Not into itself or something under it.
			let chain = content.items[row].row?.id.chain ?? []
			return chain.contains(where: ids.contains) || ids.contains(id) ? [] : .move
		default: return []
		}
	}
	func tableView(_ t: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation op: NSTableView.DropOperation) -> Bool {
		let ids = Self.tasks(info)
		guard !ids.isEmpty, let spot = spot(row, op) else { return false }
		onDrop?(ids, spot)
		return true
	}
	static func tasks(_ info: NSDraggingInfo) -> [TaskID] {
		(info.draggingPasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: .puristTasks).flatMap(Int.init) }
	}

	// MARK: Table

	func numberOfRows(in tableView: NSTableView) -> Int { content.items.count }
	func tableView(_ t: NSTableView, shouldSelectRow row: Int) -> Bool { content.items[row].row != nil }
	func tableViewSelectionDidChange(_ notification: Notification) { onSelect?() }

	func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
		let item = content.items[row]
		let cell: NSView = switch item {
		case .row: t.makeView(withIdentifier: TaskCell.id, owner: nil) ?? TaskCell()
		case .dueProject: t.makeView(withIdentifier: DueProjectCell.id, owner: nil) ?? DueProjectCell()
		case .draft: DraftCell()
		case .header, .nothing: t.makeView(withIdentifier: HeaderCell.id, owner: nil) ?? HeaderCell()
		}
		configure(cell, item)
		return cell
	}

	private func configure(_ view: NSView, _ item: ListItem) {
		switch (item, view) {
		case (.row(let row), let cell as TaskCell):
			cell.owner = self
			cell.show(row, today: today)
		case (.dueProject(let due), let cell as DueProjectCell):
			cell.show(due)
			cell.onToggle = { [weak self] in self?.onToggleProject?(due.project.path) }
			cell.onOpen = { [weak self] in self?.onGo?(.project(due.project.path)) }
		case (.draft(let new), let cell as DraftCell):
			cell.show(depth: new.depth)
			cell.field.onTyped = { [journal] in journal.set("new", .init(title: "New task", text: $0)) }
			cell.field.onCommit = { [weak self, weak cell] text in
				cell?.field.isEditable = false
				self?.onDraft?(new, text)
			}
			cell.field.onCancel = { [weak self] in self?.onDraft?(new, nil) }
		case (.header(_, let title), let cell as HeaderCell): cell.show(title)
		case (.nothing, let cell as HeaderCell): cell.show("Nothing.", faint: true)
		default: break
		}
	}

	func toggleOpen(_ id: RowID) { onToggleOpen?(id) }
	func toggleDone(_ id: RowID) { onToggleDone?(id) }
}

extension NSPasteboard.PasteboardType {
	static let puristTasks = NSPasteboard.PasteboardType("com.nathanstandage.purist.task")
	static let puristFavorite = NSPasteboard.PasteboardType("com.nathanstandage.purist.favorite")
	static let puristProject = NSPasteboard.PasteboardType("com.nathanstandage.purist.project")
}
