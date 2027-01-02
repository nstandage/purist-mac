import AppKit
import PuristCore

/// Sends keys to the shortcuts before anything else sees them, unless something is being typed.
final class MainWindow: NSWindow {
	var onKey: ((NSEvent) -> Bool)?
	var isTyping: Bool { firstResponder is NSText }
	#if DEV
	/// AppKit passes no clicks on in a window that is not shown, so tests have them sent to the view AppKit would pick.
	static var clicksForTests = false
	private(set) var pressed: NSView?
	#endif
	override func sendEvent(_ event: NSEvent) {
		#if DEV
		if Self.clicksForTests, [.leftMouseDown, .leftMouseUp].contains(event.type) {
			if event.type == .leftMouseDown { pressed = contentView?.superview?.hitTest(event.locationInWindow); pressed?.mouseDown(with: event) } else { pressed?.mouseUp(with: event) }
			return
		}
		#endif
		if event.type == .keyDown, onKey?(event) == true { return }
		super.sendEvent(event)
	}
	override func performKeyEquivalent(with event: NSEvent) -> Bool { (event.type == .keyDown && onKey?(event) == true) || super.performKeyEquivalent(with: event) }
}

/// What the menus and shortcuts do.
extension MainWindowController {
	enum Area { case sidebar, list, inspector }
	var focus: Area {
		guard let v = window?.firstResponder as? NSView else { return .list }
		if inspector.focused != nil { return .inspector }
		return v.isDescendant(of: sidebar.view) ? .sidebar : .list
	}
	private var actions: Actions { AppModel.shared.actions }
	private var snapshot: Snapshot? { AppModel.shared.store.snapshot }

	func key(_ e: NSEvent) -> Bool {
		let shortcut = Shortcut(e), typing = (window as? MainWindow)?.isTyping == true
		if typing {
			// The note keeps ↩. ⌘↩ saves it.
			if inspector.focused === inspector.note, shortcut == Shortcut(36, .command) { focusList(); return true }
			guard !shortcut.flags.isDisjoint(with: [.command, .control]), let c = AppModel.shared.preferences.command(for: shortcut, among: Command.allCases.filter(\.whileTyping)) else {
				if inspector.focused === inspector.fields.last, shortcut == Shortcut(48, []) { focusSidebar(); return true }
				return false
			}
			return run(c)
		}
		guard let c = AppModel.shared.preferences.command(for: shortcut) else { return false }
		// Controls in the inspector keep the keys that work them.
		if focus == .inspector, [.complete, .newBelow, .newAbove, .open, .close, .editTitle].contains(c) { return false }
		return run(c)
	}

	/// The selected tasks, finished ones included.
	var selectedTasks: [TaskID] { list.selectedRows.map(\.id.task).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
	private var openTasks: [TaskID] { selectedTasks.filter { AppModel.shared.store.closed[$0] == nil } }

	func canRun(_ c: Command) -> Bool {
		switch c {
		case .editTitle where focus == .sidebar, .openInObsidian where focus == .sidebar: return sidebar.selectedProject != nil
		case .editTitle where titleProject != nil, .due where titleProject != nil, .start where titleProject != nil, .openInObsidian where titleProject != nil: return true
		case .editTitle, .editNote: return openTasks.count == 1 && selectedTasks.count == 1
		case .complete, .goToProject: return !selectedTasks.isEmpty
		case .skip: return !openTasks.isEmpty && openTasks.allSatisfy { actions.task($0)?.recurrence != nil }
		case .undo: return !actions.undoSteps.isEmpty
		case .favorite3, .favorite4, .favorite5, .favorite6, .favorite7, .favorite8, .favorite9: return (snapshot?.favorites.count ?? 0) > c.favorite!
		default: return !c.isForTasks || !openTasks.isEmpty
		}
	}

	/// False when the key should go on to whatever has the keyboard.
	@discardableResult
	func run(_ c: Command) -> Bool {
		guard canRun(c) else { if c.isForTasks || c == .undo { NSSound.beep(); return true }; return false }
		switch c {
		case .newBelow: focus == .sidebar ? sidebar.newProject() : newTask(above: false)
		case .newAbove: focus == .sidebar ? sidebar.newProject() : newTask(above: true)
		case .newTask: focusList(); newTask(above: false)
		case .editTitle:
			if focus == .sidebar { sidebar.renameSelected() } else if titleProject != nil { inspect(inspector.name) } else if let id = list.selection.first { list.editTitle(id) }
		case .editNote: inspect(inspector.note)
		case .complete: toggleDone(selectedTasks)
		case .skip: actions.skip(openTasks)
		case .cancel:
			let ids = openTasks
			Ask.closing(ids, "Cancel") { [actions] in actions.cancel(ids) }
		case .delete: Ask.deleting(openTasks) { [actions] in actions.delete($0) }
		case .flag:
			let ids = openTasks, all = ids.compactMap(actions.task).allSatisfy { $0.priority == .high }
			actions.edit(ids, TaskChanges(priority: all ? Priority.none : .high))
		case .priority: inspect(inspector.priority); inspector.priority.performClick(nil)
		case .due: inspect(inspector.due)
		case .start: inspect(inspector.start)
		case .scheduled: inspect(inspector.scheduled)
		case .recurrence: inspect(inspector.recurrence)
		case .move: chooseProject()
		case .goToProject:
			guard let id = selectedTasks.first, let task = actions.task(id) else { return true }
			reveal(id, task)
		case .openInObsidian:
			if focus == .sidebar, let path = sidebar.selectedProject { AppModel.shared.openInObsidian(path) }
			else if let path = titleProject { AppModel.shared.openInObsidian(path) }
			else if let task = openTasks.first.flatMap(actions.task) { AppModel.shared.openInObsidian(task.ref.path, line: task.ref.line) }
		case .open, .close:
			guard focus == .list else { return false }
			list.setOpen(c == .open)
		case .cleanUp: cleanUp()
		case .back:
			switch focus {
			case .inspector: focusList()
			case .list: focusSidebar()
			case .sidebar: return false
			}
		case .nextArea:
			switch focus {
			case .sidebar: focusList()
			case .list: if inspectorHidden || inspector.fields.isEmpty { focusSidebar() } else { inspector.focus(inspector.fields[0]) }
			case .inspector:
				let all = inspector.fields
				guard let now = inspector.focused, let i = all.firstIndex(of: now), i + 1 < all.count else { focusSidebar(); return true }
				inspector.focus(all[i + 1])
			}
		case .inbox: go(.inbox)
		case .upcoming: go(.upcoming)
		case .favorite3, .favorite4, .favorite5, .favorite6, .favorite7, .favorite8, .favorite9: if let f = snapshot?.favorites[c.favorite!] { go(f.favorite.route) }
		case .jump: jump()
		case .search: search()
		case .processInbox: AppModel.shared.processInbox.open(over: window)
		case .inspector: inspectorHidden.toggle()
		case .undo: actions.undo()
		}
		return true
	}

	private func inspect(_ field: NSView) {
		if inspectorHidden { inspectorHidden = false }
		inspector.focus(field)
	}
	func focusList() { window?.makeFirstResponder(list.table) }
	func focusSidebar() { window?.makeFirstResponder(sidebar.outline) }

	// MARK: Finishing

	func toggleDone(_ ids: [TaskID]) {
		let closed = AppModel.shared.store.closed, open = ids.filter { closed[$0] == nil }
		if open.isEmpty { return actions.reopen(ids) }
		Ask.closing(open, "Complete") { [actions] in actions.complete(open) }
	}
	// MARK: Palettes

	/// Projects to pick from, with the Inbox when nothing is typed.
	static func projects(_ typed: String, inbox: Bool = true, except: Set<String> = [], pick: @escaping (Destination) -> Void) -> [Palette.Item] {
		guard let s = AppModel.shared.store.snapshot else { return [] }
		var out = PlaceSearch.matches(typed, projects: s.projects.filter { !except.contains($0.path) }, someday: false).map { p in
			Palette.Item(title: p.destination.name, label: p.label, dimmed: p.dimmed) { pick(p.destination) }
		}
		if inbox, typed.isEmpty || "inbox".hasPrefix(typed.lowercased()) { out.insert(.init(title: "Inbox", label: "", dimmed: false) { pick(.inbox) }, at: 0) }
		return out
	}
	func chooseProject() {
		let ids = openTasks
		guard !ids.isEmpty else { return NSSound.beep() }
		Palette.shared.open(over: window, ids.count == 1 ? "Move to…" : "Move \(ids.count) tasks to…") { [actions] typed in
			Self.projects(typed) { d in if case .project(let path, _) = d { actions.move(ids, to: .project(path)) } else { actions.move(ids, to: .inbox) } }
				+ (AppModel.shared.store.snapshot?.projectOptions.canCreate == true ? [.init(title: ids.count == 1 ? "Turn into new project…" : "New project…", label: "", dimmed: true) { [weak self] in self?.moveToNewProject(ids) }] : [])
		}
	}
	/// One task becomes the project. Several go into a new one.
	private func moveToNewProject(_ ids: [TaskID]) {
		guard ids.count > 1 else { return turnIntoProject() }
		ProjectForm.open(over: window, name: "", button: "New Project") { [actions] f in
			AppModel.shared.projects.create(f.name, area: f.area, parent: nil, status: f.status, sequential: f.sequential) { if let path = $0 { actions.move(ids, to: .project(path)) } }
		}
	}
	func jump() {
		Palette.shared.open(over: window, "Jump to…") { [weak self] typed in
			guard let s = AppModel.shared.store.snapshot else { return [] }
			@MainActor func item(_ name: String, _ label: String, _ route: Route) -> Palette.Item { .init(title: name, label: label, dimmed: false) { self?.go(route); self?.focusList() } }
			let words = typed.lowercased().split(separator: " ")
			let others = ([("Inbox", "", Route.inbox), ("Upcoming", "", .upcoming)] + s.perspectives.map { ($0.name, "Perspective", .perspective($0.id)) } + s.tags.map { ($0.name, "Tag", .tag($0.tag)) })
				.filter { o in words.allSatisfy { o.0.localizedCaseInsensitiveContains($0) } }.map { item($0.0, $0.1, $0.2) }
			let projects = PlaceSearch.matches(typed, projects: s.projects).map { p -> Palette.Item in
				guard case .project(let path, let name) = p.destination else { fatalError() }
				var i = item(name, p.label.isEmpty ? "Project" : p.label, .project(path))
				i.dimmed = p.dimmed
				return i
			}
			return others + projects
		}
	}
	/// Puts the cursor in the toolbar's search field, or opens a search box when the toolbar has no room for it.
	func search() {
		if searchBox.focus() { return }
		Palette.shared.open(over: window, "Search open tasks…") { [weak self] in self?.found($0) ?? [] }
	}
	/// Open tasks with every word that was typed.
	func found(_ typed: String) -> [Palette.Item] {
		let store = AppModel.shared.store
		guard let s = store.snapshot, !typed.isEmpty else { return [] }
		let words = typed.split(separator: " ")
		return s.tasks.values.filter { t in words.allSatisfy { t.text.localizedCaseInsensitiveContains($0) } }
			.sorted { a, b in
				let order = a.text.localizedStandardCompare(b.text)
				return order == .orderedSame ? a.key < b.key : order == .orderedAscending
			}
			.prefix(100).compactMap { t in
				guard let id = store.tracker.id(t.key) else { return nil }
				let place = t.ref.path == s.settings.inboxFile ? "Inbox" : s.project(t.ref.path)?.name ?? ((t.ref.path as NSString).lastPathComponent as NSString).deletingPathExtension
				return Palette.Item(title: t.text, label: place, dimmed: false) { [weak self] in self?.reveal(id, t); self?.focusList() }
			}
	}

	/// Goes to the list a task lives in and selects it, opening what it is under.
	func reveal(_ id: TaskID, _ task: PuristTask) {
		guard let s = snapshot else { return }
		let isInbox = task.ref.path == s.settings.inboxFile
		guard isInbox || s.project(task.ref.path) != nil else { return AppModel.shared.openInObsidian(task.ref.path, line: task.ref.line) }
		go(isInbox ? .inbox : .project(task.ref.path))
		var up = task.parent
		while let key = up { if let p = AppModel.shared.store.tracker.id(key) { openTask(p) }; up = s.tasks[key]?.parent }
		if let row = list.content.rows.first(where: { $0.id.task == id }) { list.select([row.id]) }
	}

	func menuForTasks() -> NSMenu {
		let menu = NSMenu()
		let closed = selectedTasks.allSatisfy { AppModel.shared.store.closed[$0] != nil }
		func add(_ c: Command, _ title: String? = nil) { menu.addItem(MainMenu.item(c, title)) }
		add(.complete, closed ? "Reopen" : "Complete")
		if canRun(.skip) { add(.skip) }
		add(.cancel)
		menu.addItem(.separator())
		add(.flag); add(.due); add(.start); add(.scheduled); add(.recurrence); add(.editTitle, "Edit Title"); add(.editNote)
		menu.addItem(.separator())
		add(.move)
		let turn = NSMenuItem(title: "Turn into Project…", action: #selector(turnIntoProject), keyEquivalent: "")
		turn.target = self
		menu.addItem(turn)
		menu.addItem(.separator())
		add(.goToProject); add(.openInObsidian)
		menu.addItem(.separator())
		add(.delete)
		return menu
	}
	/// Right-clicking the project's name above the list.
	func menuForTitle() -> NSMenu? {
		let menu = NSMenu()
		for (c, title) in [(Command.editTitle, "Rename"), (.start, nil), (.due, nil), (.openInObsidian, nil)] { menu.addItem(MainMenu.item(c, title)) }
		return menu
	}
	/// Right-clicking a project, tag, perspective or heading in the sidebar.
	func menuForSidebar(_ node: SidebarNode) -> NSMenu? {
		let menu = NSMenu()
		func add(_ title: String, _ act: @escaping () -> Void) { menu.addItem(ActionItem(title, act)) }
		if case .heading("perspectives") = node.id { add("New Perspective…") { PerspectiveEditor.shared.open(nil) }; return menu }
		if case .area = node.id { add("New Project") { [weak self] in self?.sidebar.newProject(from: node) }; return menu }
		guard let route = node.item.route, let favorite = Favorite(route), let s = snapshot else { return nil }
		add(s.isFavorite(favorite) ? "Remove from Favorites" : "Add to Favorites") { AppModel.shared.lists.toggle(favorite) }
		switch route {
		case .perspective(let id):
			guard let p = s.perspectives.first(where: { $0.id == id }) else { break }
			menu.addItem(.separator())
			add("Edit Perspective…") { PerspectiveEditor.shared.open(p) }
			add("Delete Perspective…") { Ask.deleting(p) {} }
		case .project(let path):
			menu.addItem(.separator())
			add("New Project Beside It") { [weak self] in self?.sidebar.newProject(from: node) }
			add("Rename") { [weak self] in self?.sidebar.rename(node) }
			menu.addItem(.separator())
			add("Open in Obsidian") { AppModel.shared.openInObsidian(path) }
		default: break
		}
		return menu
	}
	@objc func toggleFavorite(_ sender: Any?) { if let f = Favorite(route) { AppModel.shared.lists.toggle(f) } }
	@objc func toggleStartDay(_ sender: Any?) { if let s = snapshot { AppModel.shared.lists.setShowOnStartDay(!s.settings.showOnStartDay) } }
	@objc func editPerspective(_ sender: Any?) { if case .perspective(let id) = route, let p = snapshot?.perspectives.first(where: { $0.id == id }) { PerspectiveEditor.shared.open(p) } }
	@objc func newPerspective(_ sender: Any?) { PerspectiveEditor.shared.open(nil) }
	@objc func turnIntoProject() {
		guard let id = openTasks.first, let task = actions.task(id) else { return NSSound.beep() }
		ProjectForm.open(over: window, name: task.text, button: "Turn into Project") { [weak self] f in
			AppModel.shared.projects.turnIntoProject(id, name: f.name, status: f.status, area: f.area, parent: f.parent, sequential: f.sequential) { path in if let path { self?.go(.project(path)) } }
		}
	}
}
extension MainWindowController: NSMenuItemValidation {
	func validateMenuItem(_ item: NSMenuItem) -> Bool {
		switch item.action {
		case #selector(turnIntoProject): return openTasks.count == 1
		case #selector(toggleFavorite):
			let f = Favorite(route)
			item.title = f.map { snapshot?.isFavorite($0) == true } == true ? "Remove from Favorites" : "Add to Favorites"
			return f != nil
		case #selector(toggleStartDay):
			item.state = snapshot?.settings.showOnStartDay == true ? .on : .off
			return snapshot != nil
		case #selector(editPerspective): if case .perspective = route { return true }; return false
		default: return true
		}
	}
}

/// A menu item that does something of its own.
final class ActionItem: NSMenuItem {
	private let act: () -> Void
	init(_ title: String, _ act: @escaping () -> Void) {
		self.act = act
		super.init(title: title, action: #selector(run), keyEquivalent: "")
		target = self
	}
	required init(coder: NSCoder) { fatalError() }
	@objc private func run() { act() }
}

/// Questions asked before something that takes more with it than it seems to.
@MainActor
enum Ask {
	private static var actions: Actions { AppModel.shared.actions }
	private static func name(_ roots: [TaskID]) -> String { roots.count == 1 ? "“\(actions.task(roots[0])?.text ?? "")”" : "\(roots.count) tasks" }

	/// Asks when open subtasks would go too, unless Purist's own setting says not to.
	static func closing(_ ids: [TaskID], _ verb: String, then: @escaping () -> Void) {
		let under = actions.under(ids), roots = actions.roots(ids)
		guard under > 0, AppModel.shared.store.snapshot?.settings.confirmSubtasks ?? true else { return then() }
		Alerts.confirm("\(verb) \(name(roots)) and \(under) subtask\(under == 1 ? "" : "s")?", "The subtasks under \(roots.count == 1 ? "it" : "them") go too. You can undo this.", button: verb, then: then)
	}
	static func deleting(_ ids: [TaskID], then: @escaping ([TaskID]) -> Void) {
		let more = actions.linesUnder(ids), roots = actions.roots(ids)
		guard more > 0 else { return then(ids) }
		Alerts.confirm("Delete \(name(roots))?", "\(more) subtask\(more == 1 ? "" : "s") or note\(more == 1 ? "" : "s") under \(roots.count == 1 ? "it" : "them") will be deleted too. You can undo this.", button: "Delete", destructive: true) { then(ids) }
	}
	static func deleting(_ p: Perspective, then: @escaping () -> Void) {
		Alerts.confirm("Delete the perspective “\(p.name)”?", "This can’t be undone. No tasks are deleted.", button: "Delete", destructive: true) {
			AppModel.shared.lists.delete(p) { if $0 { AppModel.shared.windows.filter { $0.route == .perspective(p.id) }.forEach { $0.go(.inbox) }; then() } }
		}
	}
}

/// Asks what a new project should be.
@MainActor
enum ProjectForm {
	struct Answer { var name: String; var status: String; var area: String?; var parent: String?; var sequential: Bool }
	/// Tests answer here instead of a person.
	static var answer: ((Answer) -> Answer?)?
	static func open(over window: NSWindow?, name: String, button: String, then: @escaping (Answer) -> Void) {
		guard let s = AppModel.shared.store.snapshot else { return }
		if let problem = s.projectOptions.problem { return Alerts.show("Projects can’t be created", problem) }
		if let answer { if let a = answer(Answer(name: name, status: s.settings.activeStatus, area: nil, parent: nil, sequential: true)) { then(a) }; return }
		let alert = NSAlert()
		alert.messageText = button
		alert.addButton(withTitle: button)
		alert.addButton(withTitle: "Cancel")
		let field = NSTextField(string: name), status = NSPopUpButton(), area = NSPopUpButton(), sequential = NSButton(checkboxWithTitle: "Sequential", target: nil, action: nil)
		status.addItems(withTitles: s.projectOptions.statuses)
		status.selectItem(withTitle: AppModel.shared.preferences.newProjectStatus ?? s.settings.activeStatus)
		area.addItem(withTitle: "No area")
		area.addItems(withTitles: s.projectOptions.areas)
		sequential.state = AppModel.shared.preferences.newProjectSequential ? .on : .off
		let grid = NSGridView(views: [[NSTextField(labelWithString: "Name"), field], [NSTextField(labelWithString: "Status"), status], [NSTextField(labelWithString: "Area"), area], [NSGridCell.emptyContentView, sequential]])
		grid.column(at: 0).xPlacement = .trailing
		field.widthAnchor.constraint(equalToConstant: 260).isActive = true
		grid.frame = NSRect(origin: .zero, size: grid.fittingSize)
		alert.accessoryView = grid
		alert.window.initialFirstResponder = field
		let done: (NSApplication.ModalResponse) -> Void = { r in
			let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
			guard r == .alertFirstButtonReturn, !name.isEmpty else { return }
			then(Answer(name: name, status: status.titleOfSelectedItem ?? "", area: area.indexOfSelectedItem == 0 ? nil : area.titleOfSelectedItem, parent: nil, sequential: sequential.state == .on))
		}
		if let window { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
	}
}
