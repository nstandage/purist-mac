import AppKit
import PuristCore

/// Sends keys to the shortcuts before anything else sees them, unless something is being typed.
final class MainWindow: NSWindow {
	var onKey: ((NSEvent) -> Bool)?
	var isTyping: Bool { firstResponder is NSText }
	override func sendEvent(_ event: NSEvent) {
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
		case .editTitle, .editNote: return openTasks.count == 1 && selectedTasks.count == 1
		case .complete, .goToProject: return !selectedTasks.isEmpty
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
			if focus == .sidebar { sidebar.renameSelected() } else if let id = list.selection.first { list.editTitle(id) }
		case .editNote: inspect(inspector.note)
		case .complete: toggleDone(selectedTasks)
		case .cancel:
			let ids = openTasks
			confirmUnder(ids, "Cancel") { [actions] in actions.cancel(ids) }
		case .delete: deleteTasks(openTasks)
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
		case .processInbox: break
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

	/// Asks first when open subtasks would go too, unless Purist's own setting says not to.
	func confirmUnder(_ ids: [TaskID], _ verb: String, then: @escaping () -> Void) {
		let under = actions.under(ids), roots = actions.roots(ids)
		guard under > 0, snapshot?.settings.confirmSubtasks ?? true else { return then() }
		let what = roots.count == 1 ? "“\(actions.task(roots[0])?.text ?? "")”" : "\(roots.count) tasks"
		Alerts.confirm("\(verb) \(what) and \(under) subtask\(under == 1 ? "" : "s")?", "The subtasks under \(roots.count == 1 ? "it" : "them") go too. You can undo this.", button: verb, then: then)
	}
	func toggleDone(_ ids: [TaskID]) {
		let closed = AppModel.shared.store.closed, open = ids.filter { closed[$0] == nil }
		if open.isEmpty { return actions.reopen(ids) }
		confirmUnder(open, "Complete") { [actions] in actions.complete(open) }
	}
	func deleteTasks(_ ids: [TaskID]) {
		let more = actions.linesUnder(ids), roots = actions.roots(ids)
		guard more > 0 else { return actions.delete(ids) }
		let what = roots.count == 1 ? "“\(actions.task(roots[0])?.text ?? "")”" : "\(roots.count) tasks"
		Alerts.confirm("Delete \(what)?", "\(more) subtask\(more == 1 ? "" : "s") or notes under \(roots.count == 1 ? "it" : "them") will be deleted too. You can undo this.", button: "Delete", destructive: true) { [actions] in actions.delete(ids) }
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
	func search() {
		Palette.shared.open(over: window, "Search open tasks…") { [weak self] typed in
			guard let store = self.map({ _ in AppModel.shared.store }), let s = store.snapshot, !typed.isEmpty else { return [] }
			let words = typed.split(separator: " ")
			return s.tasks.values.filter { t in words.allSatisfy { t.text.localizedCaseInsensitiveContains($0) } }
				.sorted { a, b in
					let order = a.text.localizedStandardCompare(b.text)
					return order == .orderedSame ? a.key < b.key : order == .orderedAscending
				}
				.prefix(100).compactMap { t in
					guard let id = store.tracker.id(t.key) else { return nil }
					let place = t.ref.path == s.settings.inboxFile ? "Inbox" : s.project(t.ref.path)?.name ?? ((t.ref.path as NSString).lastPathComponent as NSString).deletingPathExtension
					return Palette.Item(title: t.text, label: place, dimmed: false) { self?.reveal(id, t); self?.focusList() }
				}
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
	@objc func turnIntoProject() {
		guard let id = openTasks.first, let task = actions.task(id) else { return NSSound.beep() }
		ProjectForm.open(over: window, name: task.text, button: "Turn into Project") { [weak self] f in
			AppModel.shared.projects.turnIntoProject(id, name: f.name, status: f.status, area: f.area, parent: f.parent, sequential: f.sequential) { path in if let path { self?.go(.project(path)) } }
		}
	}
}
extension MainWindowController: NSMenuItemValidation {
	func validateMenuItem(_ item: NSMenuItem) -> Bool { item.action != #selector(turnIntoProject) || openTasks.count == 1 }
}

/// Asks what a new project should be, for turning a task into one.
@MainActor
enum ProjectForm {
	struct Answer { var name: String; var status: String; var area: String?; var parent: String?; var sequential: Bool }
	static func open(over window: NSWindow?, name: String, button: String, then: @escaping (Answer) -> Void) {
		guard let s = AppModel.shared.store.snapshot else { return }
		if let problem = s.projectOptions.problem { return Alerts.show("Projects can’t be created", problem) }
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
