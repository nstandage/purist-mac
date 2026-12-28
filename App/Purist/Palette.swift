import AppKit
import Carbon.HIToolbox

/// A search box with a list of matches, for moving, jumping and searching.
@MainActor
final class Palette: NSObject, NSTextFieldDelegate, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
	typealias Item = SuggestionList.Item
	static let shared = Palette()
	let window: QuickAddWindow
	let field = NSTextField()
	private let table = NSTableView(), scroll = NSScrollView()
	private(set) var items: [Item] = []
	private var find: (String) -> [Item] = { _ in [] }
	private var height: NSLayoutConstraint!
	private weak var owner: NSWindow?

	override init() {
		window = QuickAddWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 60), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: true)
		super.init()
		window.titleVisibility = .hidden
		window.titlebarAppearsTransparent = true
		for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(b)?.isHidden = true }
		window.isReleasedWhenClosed = false
		window.animationBehavior = .none
		window.delegate = self
		window.onKey = { [weak self] in self?.key($0) ?? false }
		field.font = .systemFont(ofSize: 18)
		field.isBordered = false
		field.drawsBackground = false
		field.focusRingType = .none
		field.delegate = self
		let column = NSTableColumn(identifier: .init("main"))
		table.addTableColumn(column)
		table.headerView = nil
		table.style = .inset
		table.rowHeight = 26
		table.backgroundColor = .clear
		table.refusesFirstResponder = true
		table.dataSource = self
		table.delegate = self
		table.target = self
		table.action = #selector(pick)
		scroll.documentView = table
		scroll.hasVerticalScroller = true
		scroll.drawsBackground = false
		scroll.automaticallyAdjustsContentInsets = false
		let back = NSVisualEffectView()
		back.material = .popover
		back.state = .active
		for v in [field, scroll] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; back.addSubview(v) }
		height = scroll.heightAnchor.constraint(equalToConstant: 0)
		NSLayoutConstraint.activate([
			back.widthAnchor.constraint(equalToConstant: 480), height,
			field.leadingAnchor.constraint(equalTo: back.leadingAnchor, constant: 16), field.trailingAnchor.constraint(equalTo: back.trailingAnchor, constant: -16),
			field.topAnchor.constraint(equalTo: back.topAnchor, constant: 14), scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 8),
			scroll.leadingAnchor.constraint(equalTo: back.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: back.trailingAnchor),
			scroll.bottomAnchor.constraint(equalTo: back.bottomAnchor, constant: -8),
		])
		window.contentView = back
	}

	func open(over owner: NSWindow?, _ prompt: String, find: @escaping (String) -> [Item]) {
		self.owner = owner
		self.find = find
		field.placeholderString = prompt
		field.setAccessibilityLabel(prompt)
		field.stringValue = ""
		refresh()
		if let owner, owner.isVisible {
			window.setFrameTopLeftPoint(NSPoint(x: owner.frame.midX - 240, y: owner.frame.maxY - 90))
			window.makeKeyAndOrderFront(nil)
		}
		window.makeFirstResponder(field)
	}
	private func refresh() {
		items = find(field.stringValue.trimmingCharacters(in: .whitespaces))
		table.reloadData()
		if !items.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false); table.scrollRowToVisible(0) }
		height.constant = CGFloat(min(items.count, 12)) * 28 + (items.isEmpty ? 0 : 12)
		let top = window.frame.maxY
		window.contentView?.layoutSubtreeIfNeeded()
		window.setContentSize(window.contentView?.fittingSize ?? .zero)
		window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top))
	}
	func close() { window.orderOut(nil); if owner?.isVisible == true { owner?.makeKeyAndOrderFront(nil) } }
	func windowDidResignKey(_ notification: Notification) { window.orderOut(nil) }
	func controlTextDidChange(_ obj: Notification) { refresh() }

	private func key(_ e: NSEvent) -> Bool {
		guard (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
		switch Int(e.keyCode) {
		case kVK_DownArrow: step(1); return true
		case kVK_UpArrow: step(-1); return true
		case kVK_Escape: close(); return true
		case kVK_Return, kVK_ANSI_KeypadEnter: pick(); return true
		default: return false
		}
	}
	private func step(_ by: Int) {
		guard !items.isEmpty else { return }
		let row = max(0, min(items.count - 1, table.selectedRow + by))
		table.selectRowIndexes([row], byExtendingSelection: false)
		table.scrollRowToVisible(row)
	}
	@objc private func pick() {
		guard items.indices.contains(table.selectedRow) else { return NSSound.beep() }
		let item = items[table.selectedRow]
		close()
		item.pick()
	}

	func numberOfRows(in tableView: NSTableView) -> Int { items.count }
	func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? { SuggestionList.view(items[row]) }
}
