import AppKit
import PuristCore

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
	let sidebar = SidebarController()
	let list = ListController()
	private let banner = Banner()
	private(set) var route: Route = .inbox
	private var open = OpenState()
	private var observer: UUID?
	private var store: Store { AppModel.shared.store }
	/// Called when the window has closed, so the app can let go of it.
	var onClose: ((MainWindowController) -> Void)?

	init() {
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.minSize = NSSize(width: 620, height: 380)
		window.tabbingIdentifier = "main"
		window.isReleasedWhenClosed = false
		super.init(window: window)
		window.delegate = self

		let content = NSViewController()
		let stack = NSStackView(views: [banner, list.view])
		stack.orientation = .vertical
		stack.spacing = 0
		stack.alignment = .leading
		for v in stack.arrangedSubviews { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
		content.view = stack
		content.addChild(list)
		let split = NSSplitViewController()
		let side = NSSplitViewItem(sidebarWithViewController: sidebar)
		side.minimumThickness = 180
		side.maximumThickness = 420
		split.addSplitViewItem(side)
		split.addSplitViewItem(NSSplitViewItem(viewController: content))
		split.splitView.autosaveName = "main-split"
		window.contentViewController = split
		window.setContentSize(NSSize(width: 1000, height: 700))
		window.center()

		let toolbar = NSToolbar(identifier: "main")
		toolbar.delegate = self
		toolbar.displayMode = .iconOnly
		window.toolbar = toolbar
		window.toolbarStyle = .unified

		sidebar.onGo = { [weak self] in self?.go($0) }
		list.onGo = { [weak self] in self?.go($0) }
		list.onToggleOpen = { [weak self] in self?.toggleOpen($0) }
		list.onToggleProject = { [weak self] in self?.toggleProject($0) }
		observer = store.observe { [weak self] _ in self?.refresh() }
		refresh()
	}
	required init?(coder: NSCoder) { fatalError() }

	func windowWillClose(_ notification: Notification) {
		if let observer { store.stopObserving(observer) }
		onClose?(self)
	}

	func go(_ route: Route) {
		guard route != self.route else { return }
		self.route = route
		refresh()
	}

	private func toggleOpen(_ id: RowID) {
		if open.tasks.remove(id.task) == nil { open.tasks.insert(id.task) }
		refresh()
	}
	private func toggleProject(_ path: String) {
		if open.projects.remove(path) == nil { open.projects.insert(path) }
		refresh()
	}
	func openEverything() {
		open.tasks = Set(store.tracker.ids.values)
		open.projects = Set(store.snapshot?.projects.map(\.path) ?? [])
		refresh()
	}

	private func refresh() {
		showBanner()
		guard let snapshot = store.snapshot else {
			let why = store.reach.problem.map { "\($0)\n\nThere is nothing saved to show yet." } ?? "Reading your tasks…"
			list.show(ListContent(route: route, title: "Purist", empty: why), today: Day.today())
			window?.title = "Purist"
			return
		}
		sidebar.show(snapshot.sidebar, route: route)
		let content = snapshot.content(route, open: open, ids: store.tracker)
		list.show(content, today: snapshot.today)
		window?.title = content.title
	}

	private func showBanner() {
		let stuck = AppModel.shared.outbox.attention.count
		if stuck > 0 { return banner.show("\(stuck == 1 ? "One change" : "\(stuck) changes") did not go through.", button: "Show…") { AppModel.shared.attention.show() } }
		guard store.snapshot != nil else { return banner.show(nil) }
		let time = store.readAt.map { at in
			let day = Day.today(at) == Day.today() ? "" : "\(Day.relative(Day.today(at), today: Day.today())) at "
			return "\(day)\(at.formatted(date: .omitted, time: .shortened))"
		} ?? "earlier"
		if let problem = store.reach.problem { banner.show("\(problem) Showing the lists as of \(time).") }
		else if store.isOutOfDate() { banner.show("These lists are from \(time), so days like “Today” are out of date.") }
		else { banner.show(nil) }
	}

	// MARK: Toolbar

	func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace] }
	func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(t) }
	func toolbar(_ t: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? { nil }
}

/// A line above the list that says what is wrong.
final class Banner: NSView {
	private let label = NSTextField(wrappingLabelWithString: "")
	init() {
		super.init(frame: .zero)
		wantsLayer = true
		label.translatesAutoresizingMaskIntoConstraints = false
		label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
		addSubview(label)
		button.translatesAutoresizingMaskIntoConstraints = false
		button.controlSize = .small
		button.bezelStyle = .push
		button.isHidden = true
		button.target = self
		button.action = #selector(pressed)
		addSubview(button)
		NSLayoutConstraint.activate([
			label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14), label.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -10), button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14), button.centerYAnchor.constraint(equalTo: label.centerYAnchor),
			label.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 6), label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
		])
	}
	required init?(coder: NSCoder) { fatalError() }
	override func updateLayer() { layer?.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.25).cgColor }
	private let button = NSButton(title: "", target: nil, action: nil)
	private var action: (() -> Void)?
	@objc private func pressed() { action?() }
	func show(_ text: String?, button title: String? = nil, _ action: (() -> Void)? = nil) {
		self.action = action
		button.title = title ?? ""
		button.isHidden = title == nil
		label.stringValue = text ?? ""
		isHidden = text == nil
	}
	var text: String? { isHidden ? nil : label.stringValue }
}
