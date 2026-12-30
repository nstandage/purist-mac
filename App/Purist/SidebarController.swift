import AppKit
import PuristCore

/// Holds one sidebar item for the outline view, which needs objects that stay the same between refreshes.
final class SidebarNode: NSObject {
	let id: SidebarItem.ID
	var item: SidebarItem
	var children: [SidebarNode] = []
	weak var parent: SidebarNode?
	init(_ item: SidebarItem) { id = item.id; self.item = item }
}

final class SidebarOutline: NSOutlineView {
	var makeMenu: ((Int) -> NSMenu?)?
	/// It got the keyboard.
	var onFocus: (() -> Void)?
	override func becomeFirstResponder() -> Bool { defer { DispatchQueue.main.async { [weak self] in self?.onFocus?() } }; return super.becomeFirstResponder() }
	override func menu(for event: NSEvent) -> NSMenu? {
		let at = row(at: convert(event.locationInWindow, from: nil))
		return at < 0 ? nil : makeMenu?(at)
	}
}

@MainActor
final class SidebarController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
	let outline = SidebarOutline()
	private(set) var roots: [SidebarNode] = []
	private var nodes: [SidebarItem.ID: SidebarNode] = [:]
	private var settingSelection = false
	private let preferences = AppModel.shared.preferences
	var onGo: ((Route) -> Void)?
	var makeMenu: ((SidebarNode) -> NSMenu?)?
	/// A project being named: what it will be in.
	private struct NewProject { var under: SidebarItem.ID; var after: SidebarItem.ID?; var area: String?; var parent: String? }
	private var naming: NewProject?
	private var items: [SidebarItem] = [], route = Route.inbox
	private var store: Store { AppModel.shared.store }
	var selectedProject: String? { if case .project(let path) = selected?.item.route { return path }; return nil }

	override func loadView() {
		let column = NSTableColumn(identifier: .init("main"))
		outline.addTableColumn(column)
		outline.outlineTableColumn = column
		outline.headerView = nil
		outline.style = .sourceList
		outline.rowSizeStyle = .default
		outline.indentationPerLevel = 12
		outline.floatsGroupRows = false
		outline.dataSource = self
		outline.delegate = self
		outline.setAccessibilityLabel("Sidebar")
		outline.registerForDraggedTypes([.puristTasks, .puristProject, .puristFavorite])
		outline.setDraggingSourceOperationMask(.move, forLocal: true)
		outline.makeMenu = { [weak self] row in (self?.outline.item(atRow: row) as? SidebarNode).flatMap { self?.makeMenu?($0) } }
		let scroll = NSScrollView()
		scroll.documentView = outline
		scroll.hasVerticalScroller = true
		scroll.drawsBackground = false
		view = scroll
	}

	func show(_ plain: [SidebarItem], route: Route) {
		self.items = plain
		self.route = route
		let items = naming.map { withDraft(plain, $0) } ?? plain
		guard items != roots.map({ snapshot($0) }) else { return select(route) }
		var fresh: [SidebarItem.ID: SidebarNode] = [:]
		func build(_ item: SidebarItem, _ parent: SidebarNode?) -> SidebarNode {
			let node = nodes[item.id] ?? SidebarNode(item)
			node.item = item
			node.parent = parent
			node.children = item.children.map { build($0, node) }
			fresh[item.id] = node
			return node
		}
		roots = items.map { build($0, nil) }
		nodes = fresh
		settingSelection = true
		outline.reloadData()
		let folded = preferences.foldedSidebar
		func unfold(_ node: SidebarNode) {
			if !folded.contains(node.id.saved) { outline.expandItem(node) }
			node.children.forEach(unfold)
		}
		roots.forEach(unfold)
		settingSelection = false
		select(route)
	}
	private func snapshot(_ node: SidebarNode) -> SidebarItem { node.item }

	// MARK: Naming projects

	private func withDraft(_ all: [SidebarItem], _ new: NewProject) -> [SidebarItem] {
		all.map { item in
			var item = item
			item.children = withDraft(item.children, new)
			if item.id == new.under {
				let at = new.after.flatMap { a in item.children.firstIndex { $0.id == a } }.map { $0 + 1 } ?? item.children.count
				item.children.insert(.draft, at: at)
			}
			return item
		}
	}
	/// Starts a project beside the selected one, or in the selected area.
	func newProject() {
		guard let node = selected else { return NSSound.beep() }
		newProject(from: node)
	}
	func newProject(from node: SidebarNode) {
		if let why = store.snapshot?.projectOptions.problem ?? AppModel.shared.actions.offline { return Alerts.show("Projects can’t be created", why) }
		switch node.id {
		case .area(let area): naming = NewProject(under: node.id, after: nil, area: area, parent: nil)
		case .route(.project), .favorite(.project):
			guard case .project(let path) = node.item.route, let project = store.snapshot?.project(path), let real = nodes[.route(.project(path))], let up = real.parent else { return NSSound.beep() }
			let parent: String? = { if case .route(.project(let p)) = up.id { return p }; return nil }()
			naming = NewProject(under: up.id, after: real.id, area: project.area, parent: parent)
		default: return NSSound.beep()
		}
		show(items, route: route)
		guard let draft = nodes[.draft] else { naming = nil; return }
		if let up = draft.parent { outline.expandItem(up) }
		edit(draft, "", placeholder: "New project") { [weak self] name in self?.finishNaming(name) }
	}
	private func finishNaming(_ name: String?) {
		guard let new = naming else { return }
		let preferences = AppModel.shared.preferences
		guard let name else { naming = nil; return show(items, route: route) }
		AppModel.shared.projects.create(name, area: new.area, parent: new.parent, status: preferences.newProjectStatus ?? store.snapshot?.settings.activeStatus ?? "active", sequential: preferences.newProjectSequential) { [weak self] path in
			guard let self else { return }
			naming = nil
			AppModel.shared.journal.set("project", nil)
			show(items, route: route)
			if let path { onGo?(.project(path)) }
		}
	}
	func renameSelected() { if let node = selected { rename(node) } else { NSSound.beep() } }
	func rename(_ node: SidebarNode) {
		guard case .project(let path) = node.item.route, let project = store.snapshot?.project(path) else { return NSSound.beep() }
		edit(node, project.name, placeholder: "") { [weak self] name in
			AppModel.shared.journal.set("project", nil)
			if let name, name != project.name { AppModel.shared.projects.rename(path, to: name) } else if let self { outline.reloadItem(node) }
		}
	}
	/// Puts a field in a row. Calls back with the text, or nil if there is none.
	private func edit(_ node: SidebarNode, _ text: String, placeholder: String, then: @escaping (String?) -> Void) {
		let row = outline.row(forItem: node)
		guard row >= 0, let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell else { return then(nil) }
		outline.scrollRowToVisible(row)
		let field = InlineField(text)
		field.placeholderString = placeholder
		field.setAccessibilityLabel("Project name")
		field.onTyped = { AppModel.shared.journal.set("project", .init(title: "Project name", text: $0)) }
		func done(_ text: String?) {
			cell.stopEditing()
			view.window?.makeFirstResponder(outline)
			let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			if text.isEmpty { AppModel.shared.journal.set("project", nil) } else if node.id == .draft { cell.waiting(text) }
			then(text.isEmpty ? nil : text)
		}
		field.onCommit = { done($0) }
		field.onCancel = { done(nil) }
		cell.edit(field)
		view.window?.makeFirstResponder(field)
		field.currentEditor()?.selectAll(nil)
	}

	// MARK: Dragging

	func outlineView(_ o: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
		let node = item as! SidebarNode
		guard let route = node.item.route, let favorite = Favorite(route), let data = try? JSONEncoder().encode(favorite) else { return nil }
		let p = NSPasteboardItem()
		p.setData(data, forType: .puristFavorite)
		// Dragged from Favorites, a project is only a shortcut and its note stays as it is.
		if case .route(.project(let path)) = node.id { p.setString(path, forType: .puristProject) }
		return p
	}
	/// What dropping a project there means: its new properties, and its place among its siblings.
	func drop(_ path: String, on node: SidebarNode, at index: Int) -> (changes: [String: JSONValue], place: JSONValue?)? {
		// Not under itself.
		var up: SidebarNode? = node
		while let n = up { if n.id == .route(.project(path)) { return nil }; up = n.parent }
		var changes: [String: JSONValue]
		switch node.id {
		case .area(let area): changes = ["area": area.json, "parent": .null]
		case .route(.project(let parent)): changes = ["parent": .string(parent)]
		default: return nil
		}
		guard index >= 0 else { return (changes, nil) }
		let paths = node.children.compactMap { n -> String? in if case .route(.project(let p)) = n.id { return p }; return nil }
		let next = paths.dropFirst(index).first { $0 != path }, last = paths.prefix(index).last { $0 != path }
		if let next { return (changes, ["before": .string(next)]) }
		if let last { return (changes, ["after": .string(last)]) }
		return (changes, nil)
	}
	func outlineView(_ o: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
		guard let node = item as? SidebarNode else { return [] }
		if case .heading("favorites") = node.id { return Self.favorite(info) == nil || index < 0 ? [] : .move }
		if let path = info.draggingPasteboard.string(forType: .puristProject) { return drop(path, on: node, at: index) == nil ? [] : .move }
		guard index == NSOutlineViewDropOnItemIndex, !ListController.tasks(info).isEmpty else { return [] }
		switch node.item.route {
		case .inbox, .project: return .move
		default: return []
		}
	}
	func outlineView(_ o: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
		guard let node = item as? SidebarNode else { return false }
		if case .heading("favorites") = node.id {
			guard let f = Self.favorite(info), index >= 0 else { return false }
			AppModel.shared.lists.place(f, at: index)
			return true
		}
		if let path = info.draggingPasteboard.string(forType: .puristProject) {
			guard let d = drop(path, on: node, at: index) else { return false }
			AppModel.shared.projects.update(path, d.changes, place: d.place)
			return true
		}
		let ids = ListController.tasks(info)
		switch node.item.route {
		case .inbox: AppModel.shared.actions.move(ids, to: .inbox)
		case .project(let path): AppModel.shared.actions.move(ids, to: .project(path))
		default: return false
		}
		return true
	}

	private static func favorite(_ info: NSDraggingInfo) -> Favorite? { info.draggingPasteboard.data(forType: .puristFavorite).flatMap { try? JSONDecoder().decode(Favorite.self, from: $0) } }

	/// Marks where the window is. Keeps the row under Favorites if that is the one that was used.
	func select(_ route: Route) {
		if let now = selected, now.item.route == route { return }
		settingSelection = true
		defer { settingSelection = false }
		guard let node = nodes[.route(route)] ?? nodes[.favorite(route)] else { return outline.deselectAll(nil) }
		var row = outline.row(forItem: node)
		if row < 0, let favorite = nodes[.favorite(route)] { row = outline.row(forItem: favorite) }
		guard row >= 0 else { return outline.deselectAll(nil) }
		outline.selectRowIndexes([row], byExtendingSelection: false)
		outline.scrollRowToVisible(row)
	}
	func node(_ id: SidebarItem.ID) -> SidebarNode? { nodes[id] }
	func selectArea(_ name: String) { if let n = nodes[.area(name)] { outline.selectRowIndexes([outline.row(forItem: n)], byExtendingSelection: false) } }
	var selected: SidebarNode? { outline.selectedRow < 0 ? nil : outline.item(atRow: outline.selectedRow) as? SidebarNode }

	// MARK: Outline

	func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? SidebarNode)?.children.count ?? roots.count }
	func outlineView(_ o: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { (item as? SidebarNode)?.children[index] ?? roots[index] }
	func outlineView(_ o: NSOutlineView, isItemExpandable item: Any) -> Bool { !(item as! SidebarNode).children.isEmpty }
	func outlineView(_ o: NSOutlineView, isGroupItem item: Any) -> Bool { if case .heading = (item as! SidebarNode).id { return true }; return false }
	func outlineView(_ o: NSOutlineView, shouldSelectItem item: Any) -> Bool {
		switch (item as! SidebarNode).id {
		case .heading, .draft: return false
		default: return true
		}
	}

	func outlineView(_ o: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
		let node = item as! SidebarNode
		let cell = o.makeView(withIdentifier: SidebarCell.id, owner: nil) as? SidebarCell ?? SidebarCell()
		cell.show(node.item)
		cell.onAdd = { [weak self] in if case .heading = node.id { PerspectiveEditor.shared.open(nil) } else { self?.newProject(from: node) } }
		return cell
	}

	func outlineViewSelectionDidChange(_ notification: Notification) {
		guard !settingSelection, let route = selected?.item.route else { return }
		onGo?(route)
	}
	func outlineViewItemDidExpand(_ n: Notification) { remember(n, folded: false) }
	func outlineViewItemDidCollapse(_ n: Notification) { remember(n, folded: true) }
	private func remember(_ n: Notification, folded: Bool) {
		guard !settingSelection, let node = n.userInfo?["NSObject"] as? SidebarNode else { return }
		var all = preferences.foldedSidebar
		if folded { all.insert(node.id.saved) } else { all.remove(node.id.saved) }
		preferences.foldedSidebar = all
	}
}

final class SidebarCell: NSTableCellView {
	static let id = NSUserInterfaceItemIdentifier("sidebar")
	private let icon = NSImageView(), name = NSTextField(labelWithString: "")
	private let dot = NSImageView(), overdue = Pill(.systemRed, .white), today = Pill(.systemYellow, .black), count = NSTextField(labelWithString: "")

	private let add = NSButton()
	private var stack: NSStackView!
	private var editor: InlineField?
	var onAdd: (() -> Void)?
	@objc private func addPressed() { onAdd?() }
	func edit(_ field: InlineField) {
		stopEditing()
		editor = field
		stack.insertArrangedSubview(field, at: 1)
		name.isHidden = true
	}
	func stopEditing() {
		editor?.removeFromSuperview()
		editor = nil
		name.isHidden = false
	}
	/// A name that has been typed and is being saved.
	func waiting(_ text: String) { name.stringValue = text; name.alphaValue = 0.5 }
	override func prepareForReuse() { super.prepareForReuse(); stopEditing() }

	override init(frame: NSRect) {
		super.init(frame: frame)
		identifier = Self.id
		textField = name
		add.image = Icons.symbol("plus", "New project in this area")
		add.isBordered = false
		add.refusesFirstResponder = true
		add.toolTip = "New project in this area"
		add.contentTintColor = .secondaryLabelColor
		add.target = self
		add.action = #selector(addPressed)
		imageView = icon
		name.lineBreakMode = .byTruncatingTail
		name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		count.textColor = .secondaryLabelColor
		count.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
		dot.image = Icons.symbol("circle.fill", "Stalled: no next action").withSymbolConfiguration(.init(pointSize: 6, weight: .regular))
		dot.contentTintColor = .systemOrange
		dot.toolTip = "Stalled: no next action"
		overdue.toolTip = "Overdue"
		today.toolTip = "Due today"
		let spacer = NSView()
		spacer.setContentHuggingPriority(.init(1), for: .horizontal)
		stack = NSStackView(views: [icon, name, dot, spacer, overdue, today, count, add])
		stack.spacing = 5
		stack.translatesAutoresizingMaskIntoConstraints = false
		addSubview(stack)
		NSLayoutConstraint.activate([
			icon.widthAnchor.constraint(equalToConstant: 18),
			stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
			stack.centerYAnchor.constraint(equalTo: centerYAnchor),
		])
	}
	required init?(coder: NSCoder) { fatalError() }

	func show(_ item: SidebarItem) {
		name.stringValue = item.title
		toolTip = item.help
		icon.image = item.icon.flatMap(Icons.symbol(lucide:))
		icon.isHidden = item.icon == nil
		let adds: String? = switch item.id {
		case .area: "New project in this area"
		case .heading("perspectives"): "New perspective"
		default: nil
		}
		add.isHidden = adds == nil
		// Under the mouse, a heading shows its own arrow at the right edge and everything there moves. So its + follows the name.
		if case .heading = item.id { stack.insertArrangedSubview(add, at: 2) } else { stack.addArrangedSubview(add) }
		add.toolTip = adds
		add.setAccessibilityLabel(adds)
		count.stringValue = item.count > 0 ? "\(item.count)" : ""
		count.isHidden = item.count == 0
		overdue.show(item.overdue)
		today.show(item.dueToday)
		let row = item.project
		dot.isHidden = row?.stalled != true
		name.textColor = switch row?.urgency {
		case .late: .systemRed
		case .soon: .dueSoon
		case nil: .labelColor
		}
		name.alphaValue = row?.onHold == true || row?.notStarted == true ? 0.5 : 1
		if case .heading = item.id { name.textColor = .secondaryLabelColor }
		if case .area = item.id { name.textColor = .secondaryLabelColor; name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium) } else { name.font = .systemFont(ofSize: NSFont.systemFontSize) }
	}
}

/// A small count on a coloured background.
final class Pill: NSView {
	private let label = NSTextField(labelWithString: "")
	private let color: NSColor
	init(_ color: NSColor, _ text: NSColor) {
		self.color = color
		super.init(frame: .zero)
		wantsLayer = true
		label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
		label.textColor = text
		label.translatesAutoresizingMaskIntoConstraints = false
		addSubview(label)
		NSLayoutConstraint.activate([
			label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5), label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
			label.topAnchor.constraint(equalTo: topAnchor, constant: 1), label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
		])
	}
	required init?(coder: NSCoder) { fatalError() }
	override func updateLayer() {
		layer?.backgroundColor = color.cgColor
		layer?.cornerRadius = 7
	}
	func show(_ n: Int) { label.stringValue = "\(n)"; isHidden = n == 0 }
}
