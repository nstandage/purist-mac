import AppKit
import PuristCore

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
	let sidebar = SidebarController()
	let list = ListController()
	private let banner = Banner()
	let titleBar = TitleBar()
	let searchBox = SearchBox()
	private(set) var route: Route = .inbox
	private var open = OpenState()
	let inspector = Inspector()
	private lazy var side = NSSplitViewItem(inspectorWithViewController: inspector)
	private var collapsing: NSKeyValueObservation?
	/// Tasks changed here since the last clean-up.
	private var touched: Set<TaskID> = []
	private var current: ListContent?
	private var flashing: Task<Void, Never>?
	private var observer: UUID?
	private var star: NSToolbarItem?
	/// How Upcoming is shown. Only there while Upcoming is. More settings go in its menu.
	private(set) lazy var upcomingItem: NSMenuToolbarItem = {
		let i = NSMenuToolbarItem(itemIdentifier: .upcomingOptions)
		i.label = "View"
		i.toolTip = "What Upcoming shows"
		i.image = Icons.symbol("slider.horizontal.3", "What Upcoming shows")
		i.isBordered = true
		let menu = NSMenu()
		menu.addItem(withTitle: "Show Start Dates", action: #selector(toggleStartDay(_:)), keyEquivalent: "").target = self
		i.menu = menu
		return i
	}()
	private var store: Store { AppModel.shared.store }
	/// Called when the window has closed, so the app can let go of it.
	var onClose: ((MainWindowController) -> Void)?

	init() {
		let window = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
		window.minSize = NSSize(width: 620, height: 380)
		window.tabbingIdentifier = "main"
		window.isReleasedWhenClosed = false
		super.init(window: window)
		window.delegate = self

		let content = NSViewController()
		let stack = NSStackView(views: [banner, titleBar, list.view])
		stack.orientation = .vertical
		stack.spacing = 0
		stack.alignment = .leading
		for v in stack.arrangedSubviews { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
		content.view = stack
		content.addChild(list)
		let split = NSSplitViewController()
		let left = NSSplitViewItem(sidebarWithViewController: sidebar)
		left.minimumThickness = 220
		left.maximumThickness = 420
		let middle = NSSplitViewItem(viewController: content)
		middle.minimumThickness = 320
		side.minimumThickness = 260
		side.maximumThickness = 420
		side.canCollapseFromWindowResize = false
		split.addSplitViewItem(left)
		split.addSplitViewItem(middle)
		split.addSplitViewItem(side)
		// Not "main-split": what was saved under that has two panes.
		split.splitView.autosaveName = "main-split-inspector"
		window.contentViewController = split
		window.setContentSize(NSSize(width: 1000, height: 700))
		window.center()
		// Its fields are filled in even while it is shut.
		inspector.loadViewIfNeeded()
		side.isCollapsed = AppModel.shared.preferences.hidesInspector

		let toolbar = NSToolbar(identifier: "main")
		toolbar.delegate = self
		toolbar.displayMode = .iconOnly
		window.toolbar = toolbar
		window.toolbarStyle = .unified
		// The name is above the list. The window keeps it for tabs and the Window menu.
		window.titleVisibility = .hidden
		searchBox.find = { [weak self] in self?.found($0) ?? [] }
		searchBox.onLeave = { [weak self] in self?.focusList() }

		sidebar.onGo = { [weak self] in self?.go($0) }
		list.onGo = { [weak self] in self?.go($0) }
		list.onToggleOpen = { [weak self] in self?.toggleOpen($0) }
		list.onToggleProject = { [weak self] in self?.toggleProject($0) }
		list.onSelect = { [weak self] in
			if self?.list.selection.isEmpty == false { self?.nothingSelected = false }
			self?.inspect()
			self?.markTitle()
		}
		list.onTitle = { [weak self] in self?.selectTitle() }
		list.table.onEmptyClick = { [weak self] in self?.selectNothing() }
		titleBar.onEmptyClick = { [weak self] in self?.selectNothing(); self?.focusList() }
		sidebar.outline.onFocus = { [weak self] in self?.nothingSelected = false; self?.inspect(); self?.markTitle() }
		list.table.onFocus = { [weak self] in self?.markTitle() }
		titleBar.makeMenu = { [weak self] in self?.menuForTitle() }
		list.onToggleDone = { [weak self] in self?.toggleDone([$0.task]) }
		list.onEditTitle = { AppModel.shared.actions.edit([$0], TaskChanges(text: $1)) }
		list.onDraft = { [weak self] in self?.finishDraft($0, $1) }
		list.onDrop = { [weak self] ids, spot in
			self?.touched.subtract(ids)
			AppModel.shared.actions.move(ids, to: spot, stay: false)
		}
		list.makeMenu = { [weak self] in self?.menuForTasks() }
		sidebar.makeMenu = { [weak self] in self?.menuForSidebar($0) }
		inspector.onGo = { [weak self] in self?.go($0) }
		inspector.onMove = { [weak self] in self?.chooseProject() }
		inspector.onLeave = { [weak self] in self?.focusList() }
		inspector.onChooseParent = { [weak self] path in
			Palette.shared.open(over: self?.window, "Parent project…") { typed in
				(typed.isEmpty ? [.init(title: "None", label: "", dimmed: false) { AppModel.shared.projects.update(path, ["parent": .null]) }] : [])
					+ MainWindowController.projects(typed, inbox: false, except: [path]) { d in if case .project(let to, _) = d { AppModel.shared.projects.update(path, ["parent": .string(to)]) } }
			}
		}
		// Dragging the divider shuts or opens it too.
		collapsing = side.observe(\.isCollapsed) { [weak self] _, _ in MainActor.assumeIsolated { self?.inspectorMoved() } }
		window.onKey = { [weak self] in self?.key($0) ?? false }
		observer = store.observe { [weak self] _ in self?.refresh() }
		refresh()
	}
	required init?(coder: NSCoder) { fatalError() }

	/// Or what was found would stay in front of other apps.
	func windowDidResignKey(_ notification: Notification) { searchBox.suggestions.close(); markTitle() }
	func windowDidBecomeKey(_ notification: Notification) { markTitle() }
	func windowWillClose(_ notification: Notification) {
		if let observer { store.stopObserving(observer) }
		onClose?(self)
	}

	func go(_ route: Route) {
		guard route != self.route else { return }
		self.route = route
		nothingSelected = false
		touched = []
		current = nil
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
	func openTask(_ id: TaskID) { if open.tasks.insert(id).inserted { refresh() } }

	/// These changed, so their rows stay where they are.
	func touch(_ ids: [TaskID]) { touched.formUnion(ids); refresh() }
	/// Takes away rows that no longer belong.
	func cleanUp() {
		touched = []
		current = nil
		let selected = list.selection
		refresh()
		list.select(selected, scroll: false)
	}
	func renamed(_ old: String, _ new: String) {
		if open.projects.remove(old) != nil { open.projects.insert(new) }
		if route == .project(old) { go(.project(new)) }
	}

	var inspectorHidden: Bool {
		get { side.isCollapsed }
		set {
			if newValue, inspector.focused != nil { focusList() }
			side.isCollapsed = newValue
			// Now, not when the observer gets to it: a shortcut goes straight on to a field.
			inspectorMoved()
		}
	}
	private func inspectorMoved() {
		if inspectorHidden, inspector.focused != nil { focusList() }
		AppModel.shared.preferences.hidesInspector = inspectorHidden
		inspect()
	}
	/// Everything was deselected by clicking an empty place, the project's name too.
	private var nothingSelected = false
	/// The project whose name is selected: the one shown, when none of its tasks are, unless nothing is.
	var titleProject: String? {
		guard case .project(let path) = route, !nothingSelected, list.selection.isEmpty, store.snapshot?.project(path) != nil else { return nil }
		return path
	}
	private func markTitle() {
		titleBar.mark(selected: titleProject != nil, active: window?.firstResponder === list.table && window?.isKeyWindow == true)
	}
	private func selectTitle() {
		nothingSelected = false
		list.table.deselectAll(nil)
		focusList()
		inspect()
		markTitle()
	}
	private func selectNothing() {
		nothingSelected = true
		list.table.deselectAll(nil)
		inspect()
		markTitle()
	}
	private func inspect() {
		guard !inspectorHidden else { return }
		let ids = selectedTasks
		if !ids.isEmpty { inspector.show(.tasks(ids)) } else if case .project(let path) = route, !nothingSelected { inspector.show(.project(path)) } else { inspector.show(.nothing) }
	}

	/// Says something for a few seconds.
	func flash(_ text: String) {
		flashing?.cancel()
		banner.show(text)
		flashing = Task { [weak self] in
			try? await Task.sleep(nanoseconds: 8_000_000_000)
			guard !Task.isCancelled else { return }
			self?.flashing = nil
			self?.showBanner()
		}
	}

	// MARK: New tasks

	/// Where the task being typed will go.
	private var draftSpot = Spot.inbox

	/// Opens a row to type a task in, beside the selected one.
	func newTask(above: Bool) {
		if let why = AppModel.shared.actions.offline {
			return Alerts.show("Not while Obsidian can’t be reached", "\(why) Use quick add: it keeps the task until it can be sent.")
		}
		guard var now = current, let s = store.snapshot else { return }
		let rows = list.selectedRows.filter { store.closed[$0.id.task] == nil }
		let new: NewRow, at: Int
		if let r = above ? rows.first : rows.last, let i = now.items.firstIndex(where: { $0.row?.id == r.id }) {
			new = NewRow(section: r.id.section, above: Array(r.id.chain.dropLast()), depth: r.depth)
			var end = i + 1
			while end < now.items.count, let n = now.items[end].row, n.id.section == r.id.section, n.id.chain.starts(with: r.id.chain) { end += 1 }
			at = above ? i : end
			draftSpot = above ? .before(r.id.task) : .after(r.id.task)
		} else {
			// Nothing selected: this project, or the Inbox.
			var section = now.items.last?.section ?? "new", end = now.items.count
			if case .project(let path) = route {
				draftSpot = .project(path)
				if let last = now.items.lastIndex(where: { $0.row?.task.ref.path == path }) { section = now.items[last].section; end = last + 1 }
			} else {
				draftSpot = .inbox
				if route != .inbox { section = "new" }
			}
			_ = s
			new = NewRow(section: section, above: [], depth: 0)
			at = end
		}
		now.items.removeAll { if case .draft = $0 { return true }; return false }
		now.items.insert(.draft(new), at: min(at, now.items.count))
		current = now
		list.show(now, today: s.today)
		list.focusDraft()
	}
	private func finishDraft(_ row: NewRow, _ text: String?) {
		func drop() {
			current?.items.removeAll { $0.id == .draft(row.id) }
			AppModel.shared.journal.set("new", nil)
			refresh()
		}
		let hadFocus = (window as? MainWindow)?.isTyping ?? false
		let text = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
		if hadFocus || window?.firstResponder === window { focusList() }
		guard !text.isEmpty else { return drop() }
		AppModel.shared.actions.add(text, at: draftSpot) { [weak self] id in
			guard let self else { return }
			guard let id, let task = AppModel.shared.actions.task(id), let i = current?.items.firstIndex(where: { $0.id == .draft(row.id) }) else { return drop() }
			AppModel.shared.journal.set("new", nil)
			let made = RowID(section: row.section, chain: row.above + [id])
			// In this place even if it doesn't belong in the view, until the next clean-up.
			current?.items.removeAll { $0.row?.id.task == id }
			let at = min(i, current?.items.firstIndex { $0.id == .draft(row.id) } ?? i)
			current?.items[at] = .row(ListRow(id: made, task: task, depth: row.depth, dimmed: false, source: nil, crumb: nil, open: false))
			touched.insert(id)
			refresh()
			list.select([made])
		}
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
			titleBar.show("Purist")
			markTitle()
			return
		}
		sidebar.show(snapshot.sidebar, route: route)
		let content = ListState(snapshot: snapshot, ids: store.tracker, open: open, closed: store.closed, touched: touched).content(route, after: current)
		current = content
		list.show(content, today: snapshot.today)
		window?.title = content.title
		if case .project(let path) = route, snapshot.project(path) != nil { titleBar.show(content.title) { [weak self] in self?.selectTitle() } } else { titleBar.show(content.title) }
		upcomingItem.isHidden = route != .upcoming
		markTitle()
		showStar()
		inspect()
	}

	private func showBanner() {
		guard flashing == nil else { return }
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

	func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { [.toggleSidebar, .upcomingOptions, .flexibleSpace, .processInbox, .favorite, .newTask, .cleanUp, .search, .inspector] }
	func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(t) }
	func toolbar(_ t: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
		func make(_ c: Command, _ symbol: String) -> NSToolbarItem {
			let i = NSToolbarItem(itemIdentifier: id)
			i.label = c.title
			i.toolTip = "\(c.title)\(AppModel.shared.preferences.shortcuts(c).first.map { " (\($0.label))" } ?? "")"
			i.image = Icons.symbol(symbol, c.title)
			i.isBordered = true
			i.target = self
			i.action = #selector(toolbarPressed(_:))
			return i
		}
		switch id {
		case .newTask: return make(.newTask, "plus")
		case .processInbox: return make(.processInbox, "tray.and.arrow.up")
		case .favorite:
			let i = NSToolbarItem(itemIdentifier: id)
			i.label = "Favorite"
			i.isBordered = true
			i.target = self
			i.action = #selector(toggleFavorite)
			star = i
			showStar()
			return i
		case .cleanUp: return make(.cleanUp, "sparkles")
		case .upcomingOptions: return upcomingItem
		case .search:
			searchBox.item.toolTip = "Search open tasks\(AppModel.shared.preferences.shortcuts(.search).first.map { " (\($0.label))" } ?? "")"
			return searchBox.item
		case .inspector: return make(.inspector, "sidebar.trailing")
		default: return nil
		}
	}
	private func showStar() {
		let f = Favorite(route), on = f.map { store.snapshot?.isFavorite($0) == true } ?? false
		star?.image = Icons.symbol(on ? "star.fill" : "star", on ? "Remove from favorites" : "Add to favorites")
		star?.toolTip = on ? "Remove from favorites" : "Add to favorites"
	}
	@objc private func toolbarPressed(_ item: NSToolbarItem) {
		switch item.itemIdentifier {
		case .newTask: run(.newTask)
		case .cleanUp: run(.cleanUp)
		case .processInbox: run(.processInbox)
		default: run(.inspector)
		}
	}
}

extension MainWindowController: NSToolbarItemValidation {
	func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
		switch item.itemIdentifier {
		case .favorite: Favorite(route) != nil
		case .processInbox: (store.snapshot?.counts.inbox ?? 0) > 0
		default: true
		}
	}
}

extension NSToolbarItem.Identifier {
	static let upcomingOptions = Self("upcomingOptions"), search = Self("search"), processInbox = Self("processInbox"), favorite = Self("favorite"), newTask = Self("newTask"), cleanUp = Self("cleanUp"), inspector = Self("inspector")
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
