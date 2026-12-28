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
	var onKey: ((NSEvent) -> Bool)?
	override func keyDown(with event: NSEvent) { if onKey?(event) != true { super.keyDown(with: event) } }
}

@MainActor
final class SidebarController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
	let outline = SidebarOutline()
	private(set) var roots: [SidebarNode] = []
	private var nodes: [SidebarItem.ID: SidebarNode] = [:]
	private var settingSelection = false
	private let preferences = AppModel.shared.preferences
	var onGo: ((Route) -> Void)?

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
		let scroll = NSScrollView()
		scroll.documentView = outline
		scroll.hasVerticalScroller = true
		scroll.drawsBackground = false
		view = scroll
	}

	func show(_ items: [SidebarItem], route: Route) {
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
	var selected: SidebarNode? { outline.selectedRow < 0 ? nil : outline.item(atRow: outline.selectedRow) as? SidebarNode }

	// MARK: Outline

	func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? SidebarNode)?.children.count ?? roots.count }
	func outlineView(_ o: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { (item as? SidebarNode)?.children[index] ?? roots[index] }
	func outlineView(_ o: NSOutlineView, isItemExpandable item: Any) -> Bool { !(item as! SidebarNode).children.isEmpty }
	func outlineView(_ o: NSOutlineView, isGroupItem item: Any) -> Bool { if case .heading = (item as! SidebarNode).id { return true }; return false }
	func outlineView(_ o: NSOutlineView, shouldSelectItem item: Any) -> Bool {
		if case .heading = (item as! SidebarNode).id { return false }
		return true
	}

	func outlineView(_ o: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
		let node = item as! SidebarNode
		let cell = o.makeView(withIdentifier: SidebarCell.id, owner: nil) as? SidebarCell ?? SidebarCell()
		cell.show(node.item)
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

	override init(frame: NSRect) {
		super.init(frame: frame)
		identifier = Self.id
		textField = name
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
		let stack = NSStackView(views: [icon, name, dot, spacer, overdue, today, count])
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
