import AppKit

/// The choices under a field. It never takes the keyboard: the field keeps it and passes the arrow keys on.
@MainActor
final class SuggestionList: NSObject, NSTableViewDataSource, NSTableViewDelegate {
	struct Item { var title: String; var label: String; var dimmed: Bool; var pick: @MainActor () -> Void }
	private let window: NSPanel
	private let table = NSTableView()
	private let scroll = NSScrollView()
	private(set) var items: [Item] = []
	var isOpen: Bool { !items.isEmpty }
	var selected: Int { table.selectedRow }

	override init() {
		window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
		super.init()
		window.isOpaque = false
		window.backgroundColor = .clear
		window.hasShadow = true
		window.hidesOnDeactivate = false
		// Or it would bring a hidden app back from under quick add.
		window.canHide = false
		window.isReleasedWhenClosed = false
		window.level = .popUpMenu
		window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
		let column = NSTableColumn(identifier: .init("main"))
		table.addTableColumn(column)
		table.headerView = nil
		table.style = .plain
		table.rowHeight = 24
		table.intercellSpacing = .zero
		table.backgroundColor = .clear
		table.refusesFirstResponder = true
		table.dataSource = self
		table.delegate = self
		table.target = self
		table.action = #selector(clicked)
		scroll.documentView = table
		scroll.automaticallyAdjustsContentInsets = false
		scroll.drawsBackground = false
		let back = NSVisualEffectView()
		back.material = .menu
		back.state = .active
		back.wantsLayer = true
		back.layer?.cornerRadius = 7
		back.layer?.masksToBounds = true
		scroll.autoresizingMask = [.width, .height]
		back.addSubview(scroll)
		window.contentView = back
	}

	func show(_ new: [Item], under view: NSView, minWidth: CGFloat = 0) {
		items = new
		// At once: anything below that lays out the table must not ask for rows that are gone.
		table.reloadData()
		guard !new.isEmpty, let parent = view.window else { return close() }
		let below = parent.convertToScreen(view.convert(view.bounds, to: nil))
		let height = CGFloat(min(new.count, 9)) * 24
		var frame = NSRect(x: below.minX, y: below.minY - height - 3, width: max(below.width, minWidth), height: height)
		if let screen = parent.screen { frame.origin.x = max(screen.visibleFrame.minX, min(frame.minX, screen.visibleFrame.maxX - frame.width)) }
		if let screen = parent.screen, frame.minY < screen.visibleFrame.minY { frame.origin.y = below.maxY + 3 }
		window.setFrame(frame, display: true)
		// The rows are made after the window has its size, and leave room for a scroll bar that is always there.
		scroll.frame = NSRect(origin: .zero, size: frame.size)
		scroll.hasVerticalScroller = new.count > 9
		scroll.tile()
		table.tableColumns[0].width = scroll.contentSize.width
		table.reloadData()
		table.selectRowIndexes([0], byExtendingSelection: false)
		table.scroll(.zero)
		if parent.isVisible, window.parent == nil { parent.addChildWindow(window, ordered: .above) }
	}
	func close() {
		items = []
		table.reloadData()
		window.parent?.removeChildWindow(window)
		window.orderOut(nil)
	}
	func move(_ by: Int) {
		guard isOpen else { return }
		let row = max(0, min(items.count - 1, table.selectedRow + by))
		table.selectRowIndexes([row], byExtendingSelection: false)
		table.scrollRowToVisible(row)
	}
	func pick() {
		guard items.indices.contains(table.selectedRow) else { return }
		let item = items[table.selectedRow]
		close()
		item.pick()
	}
	@objc private func clicked() { pick() }

	func numberOfRows(in tableView: NSTableView) -> Int { items.count }
	func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? { items.indices.contains(row) ? Self.view(items[row]) : nil }
	static func view(_ item: Item) -> NSView {
		let title = NSTextField(labelWithString: item.title), label = NSTextField(labelWithString: item.label)
		title.lineBreakMode = .byTruncatingTail
		title.textColor = item.dimmed ? .secondaryLabelColor : .labelColor
		title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		label.textColor = .tertiaryLabelColor
		label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
		let spacer = NSView()
		spacer.setContentHuggingPriority(.init(1), for: .horizontal)
		let stack = NSStackView(views: [title, spacer, label]), cell = NSTableCellView()
		stack.distribution = .fill
		stack.translatesAutoresizingMaskIntoConstraints = false
		cell.addSubview(stack)
		NSLayoutConstraint.activate([
			stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8), stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
			stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
		])
		return cell
	}
}
