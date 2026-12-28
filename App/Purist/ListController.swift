import AppKit
import PuristCore

final class TaskTable: NSTableView {
	var onKey: ((NSEvent) -> Bool)?
	override func keyDown(with event: NSEvent) { if onKey?(event) != true { super.keyDown(with: event) } }
}

/// What stays the same about an item from one refresh to the next.
private enum ItemID: Hashable {
	case header(String), dueProject(String, String), row(RowID), nothing(String)
	init(_ item: ListItem) {
		switch item {
		case .header(let s, _): self = .header(s)
		case .dueProject(let d): self = .dueProject(d.section, d.project.path)
		case .row(let r): self = .row(r.id)
		case .nothing(let s): self = .nothing(s)
		}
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
	var onToggleDone: ((RowID) -> Void)?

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
		let before = old.items.map(ItemID.init), after = new.items.map(ItemID.init)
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

	// MARK: Table

	func numberOfRows(in tableView: NSTableView) -> Int { content.items.count }
	func tableView(_ t: NSTableView, shouldSelectRow row: Int) -> Bool { content.items[row].row != nil }
	func tableViewSelectionDidChange(_ notification: Notification) { onSelect?() }

	func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
		let item = content.items[row]
		let cell: NSView = switch item {
		case .row: t.makeView(withIdentifier: TaskCell.id, owner: nil) ?? TaskCell()
		case .dueProject: t.makeView(withIdentifier: DueProjectCell.id, owner: nil) ?? DueProjectCell()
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
		case (.header(_, let title), let cell as HeaderCell): cell.show(title)
		case (.nothing, let cell as HeaderCell): cell.show("Nothing.", faint: true)
		default: break
		}
	}

	func toggleOpen(_ id: RowID) { onToggleOpen?(id) }
	func toggleDone(_ id: RowID) { onToggleDone?(id) }
	func openNote(_ path: String, line: Int) { AppModel.shared.openInObsidian(path, line: line) }
}
