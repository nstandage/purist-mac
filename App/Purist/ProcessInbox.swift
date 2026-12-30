import AppKit
import Carbon.HIToolbox
import PuristCore

/// What can be done with the task in Process Inbox, with the keys Purist uses in Obsidian.
enum ProcessAction: String, CaseIterable {
	case move, edit, newProject, addToNewProject, skip, complete, cancel, delete
	var title: String {
		switch self {
		case .move: "Move"
		case .edit: "Edit Details"
		case .newProject: "Turn into Project…"
		case .addToNewProject: "Add to New Project…"
		case .skip: "Skip"
		case .complete: "Complete"
		case .cancel: "Cancel Task"
		case .delete: "Delete"
		}
	}
	var standard: [Shortcut] {
		switch self {
		case .move: [Shortcut(kVK_Return, [])]
		case .edit: [Shortcut(kVK_Return, .command)]
		case .newProject: [Shortcut(kVK_ANSI_P, [.command, .shift])]
		case .addToNewProject: [Shortcut(kVK_ANSI_N, [.command, .shift])]
		case .skip: [Shortcut(kVK_RightArrow, .command)]
		case .complete: [Shortcut(kVK_ANSI_D, .command)]
		case .cancel: [Shortcut(kVK_Delete, .command)]
		case .delete: [Shortcut(kVK_Delete, [.command, .shift])]
		}
	}
}

/// One Inbox task at a time, with a project search. The next one shows at once, while the change is being made.
@MainActor
final class ProcessInbox: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
	let window: QuickAddWindow
	let count = NSTextField(labelWithString: ""), name = NSTextField(), search = NSTextField()
	let priority = TabPopUp(), start = DayField("Start"), due = DayField("Due"), scheduled = DayField("Scheduled"), recurrence = NSTextField()
	let children = LinkLabel()
	private let childScroll = NSScrollView(), table = NSTableView(), scroll = NSScrollView(), done = NSButton()
	private var childHeight: NSLayoutConstraint!, body: NSStackView!
	private var buttons: [ProcessAction: NSButton] = [:]
	private(set) var choices: [Palette.Item] = []

	/// What has been typed for a task and not saved yet, by field.
	private struct Typed { var text: [String: String] = [:]; var priority: Priority? }
	private var typed: [TaskID: Typed] = [:]
	private var skipped: Set<TaskID> = [], handled: Set<TaskID> = []
	private(set) var queue: [TaskID] = []
	private(set) var current: TaskID?
	private var observer: UUID?
	private var store: Store { AppModel.shared.store }
	private var actions: Actions { AppModel.shared.actions }
	private var fields: [(key: String, field: NSTextField)] { [("Title", name), ("Start", start), ("Due", due), ("Scheduled", scheduled), ("Repeat", recurrence)] }

	override init() {
		window = QuickAddWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 520), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
		super.init()
		window.title = "Process Inbox"
		window.isReleasedWhenClosed = false
		window.hidesOnDeactivate = false
		window.minSize = NSSize(width: 560, height: 420)
		window.delegate = self
		window.onKey = { [weak self] in self?.key($0) ?? false }

		func small(_ l: NSTextField) -> NSTextField { l.font = .systemFont(ofSize: NSFont.smallSystemFontSize); l.textColor = .secondaryLabelColor; return l }
		func column(_ label: NSTextField, _ f: NSView) -> NSStackView {
			let s = NSStackView(views: [label, f])
			s.orientation = .vertical
			s.alignment = .leading
			s.spacing = 3
			f.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true
			return s
		}
		for f in [name, search, recurrence] { f.isBezeled = true; f.bezelStyle = .roundedBezel; f.cell?.isScrollable = true; f.cell?.usesSingleLineMode = true }
		for f in fields.map(\.field) + [search] { f.delegate = self }
		name.font = .systemFont(ofSize: 16, weight: .medium)
		name.setAccessibilityLabel("Task title")
		search.setAccessibilityLabel("Search projects")
		search.placeholderString = "Search projects…"
		recurrence.setAccessibilityLabel("Repeat")
		priority.addItems(withTitles: Priority.allCases.map { $0 == .none ? "No priority" : $0.title })
		priority.setAccessibilityLabel("Priority")
		priority.target = self
		priority.action = #selector(priorityChosen)
		let details = NSStackView(views: [column(small(NSTextField(labelWithString: "Priority")), priority), column(start.label, start), column(due.label, due), column(scheduled.label, scheduled), column(small(NSTextField(labelWithString: "Repeat")), recurrence)])
		details.distribution = .fillEqually
		details.spacing = 8

		children.perform = { [weak self] part in
			let note = self?.current.flatMap { self?.actions.task($0) }?.ref.path ?? ""
			self?.close()
			AppModel.shared.open(part, from: note)
		}
		children.translatesAutoresizingMaskIntoConstraints = false
		childScroll.documentView = children
		childScroll.hasVerticalScroller = true
		childScroll.drawsBackground = false
		children.leadingAnchor.constraint(equalTo: childScroll.contentView.leadingAnchor).isActive = true
		children.topAnchor.constraint(equalTo: childScroll.contentView.topAnchor).isActive = true
		children.widthAnchor.constraint(equalTo: childScroll.contentView.widthAnchor).isActive = true
		childHeight = childScroll.heightAnchor.constraint(equalToConstant: 0)
		childHeight.isActive = true

		table.addTableColumn(NSTableColumn(identifier: .init("main")))
		table.headerView = nil
		table.style = .inset
		table.rowHeight = 24
		table.refusesFirstResponder = true
		table.dataSource = self
		table.delegate = self
		table.target = self
		table.doubleAction = #selector(doubleClicked)
		table.setAccessibilityLabel("Projects")
		scroll.documentView = table
		scroll.hasVerticalScroller = true
		scroll.borderType = .bezelBorder

		func row(_ all: [ProcessAction]) -> NSStackView {
			let s = NSStackView(views: all.map { a in
				let b = NSButton(title: a.title, target: self, action: #selector(pressed(_:)))
				b.identifier = .init(a.rawValue)
				b.refusesFirstResponder = true
				b.setAccessibilityLabel(a.title)
				buttons[a] = b
				return b
			})
			s.distribution = .fillEqually
			return s
		}
		let rows = [row([.move, .edit, .newProject, .addToNewProject]), row([.skip, .complete, .cancel, .delete])]
		body = NSStackView(views: [name, details, childScroll, search, scroll] + rows)
		body.orientation = .vertical
		body.alignment = .leading
		body.spacing = 10
		body.detachesHiddenViews = true
		for v in body.arrangedSubviews { v.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true }
		scroll.setContentHuggingPriority(.init(1), for: .vertical)
		scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
		done.title = "Done"
		done.bezelStyle = .push
		done.target = self
		done.action = #selector(close)
		let root = NSView()
		for v in [small(count), body!, done] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
		NSLayoutConstraint.activate([
			count.topAnchor.constraint(equalTo: root.topAnchor, constant: 14), count.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18), count.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -18),
			body.topAnchor.constraint(equalTo: count.bottomAnchor, constant: 8), body.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16), body.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
			body.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
			done.centerXAnchor.constraint(equalTo: root.centerXAnchor), done.topAnchor.constraint(equalTo: count.bottomAnchor, constant: 24),
		])
		window.contentView = root
		window.setContentSize(NSSize(width: 620, height: 520))
	}

	func open(over owner: NSWindow?) {
		if observer == nil {
			skipped = []
			current = nil
			observer = store.observe { [weak self] _ in self?.refresh() }
		}
		for (a, b) in buttons { b.title = AppModel.shared.preferences.shortcuts(a).first.map { "\(a.title)  \($0.label)" } ?? a.title }
		refresh()
		if let owner, owner.isVisible {
			if !window.isVisible { window.setFrameTopLeftPoint(NSPoint(x: owner.frame.midX - window.frame.width / 2, y: owner.frame.maxY - 60)) }
			window.makeKeyAndOrderFront(nil)
		}
	}
	@objc func close() { window.close() }
	func windowWillClose(_ notification: Notification) {
		if let observer { store.stopObserving(observer) }
		observer = nil
	}

	// MARK: Showing

	private func refresh() {
		queue = ProcessQueue.tasks(store, skipped: skipped, handled: handled)
		guard let id = queue.first, let task = actions.task(id) else {
			current = nil
			body.isHidden = true
			done.isHidden = false
			count.stringValue = "Nothing left to process."
			if window.firstResponder is NSText { window.makeFirstResponder(nil) }
			return
		}
		body.isHidden = false
		done.isHidden = true
		let place = task.ref.path == store.snapshot?.settings.inboxFile ? "Inbox" : ((task.ref.path as NSString).lastPathComponent as NSString).deletingPathExtension
		count.stringValue = "\(queue.count) to process · from \(place)" + (actions.offline.map { " · \($0) You can only complete tasks now." } ?? "")
		let isNew = id != current
		current = id
		fill(task, typed[id] ?? Typed())
		if isNew { search.stringValue = "" }
		find(keep: !isNew)
		if isNew { window.makeFirstResponder(search) }
	}
	private func fill(_ t: PuristTask, _ was: Typed) {
		let today = Day.today()
		func put(_ f: NSTextField, _ s: String) { if f.stringValue != s { f.stringValue = s } }
		put(name, was.text["Title"] ?? t.text)
		put(recurrence, was.text["Repeat"] ?? t.recurrence ?? "")
		for (f, day) in [(start, t.start), (due, t.due), (scheduled, t.scheduled)] {
			let own = day.map { Day.relative($0, today: today) } ?? ""
			if f.shown != own { f.set(own) }
			put(f, was.text[f.name] ?? own)
			f.explain()
		}
		priority.selectItem(at: Priority.allCases.firstIndex(of: was.priority ?? t.priority)!)
		let text = NSMutableAttributedString(), font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
		if !t.children.isEmpty {
			text.append(NSAttributedString(string: t.under, attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor]))
			for c in t.children {
				let sub = c.task.flatMap { store.snapshot?.tasks[$0] }
				let style = NSMutableParagraphStyle()
				style.firstLineHeadIndent = CGFloat(c.depth) * 18
				style.headIndent = style.firstLineHeadIndent + 16
				let line = NSMutableAttributedString(string: "\n\(c.kind == "task" ? "☐" : "•") ", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
				line.append(RowText.parts(sub?.text ?? c.text ?? "", sub.map(\.parts) ?? t.notes.first { $0.line == c.line }?.parts, font: font, color: .labelColor))
				line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 1, length: line.length - 1))
				text.append(line)
			}
		}
		if children.attributedStringValue != text { children.attributedStringValue = text }
		childScroll.isHidden = t.children.isEmpty
		childScroll.toolTip = "These move or are deleted along with the task"
		childHeight.constant = min(130, CGFloat(t.children.count + 1) * 19)
	}

	/// The project a task links to first, then the rest, then a new one.
	private func find(keep: Bool) {
		guard let s = store.snapshot, let id = current, let task = actions.task(id) else { return }
		let row = table.selectedRow, typed = search.stringValue.trimmingCharacters(in: .whitespaces)
		var places = PlaceSearch.matches(typed, projects: s.projects, someday: false)
		if typed.isEmpty, let linked = (task.parts ?? []).lazy.filter({ $0.kind == .link }).compactMap({ s.project(linkedTo: $0.target ?? "") }).first,
			let i = places.firstIndex(where: { if case .project(linked.path, _) = $0.destination { return true }; return false }) { places.insert(places.remove(at: i), at: 0) }
		choices = places.map { p in
			Palette.Item(title: p.destination.name, label: p.label, dimmed: p.dimmed) { [weak self] in if case .project(let path, _) = p.destination { self?.file(id, to: .project(path)) } }
		}
		if s.projectOptions.canCreate { choices.append(.init(title: "Turn into new project…", label: "", dimmed: false) { [weak self] in self?.turnIntoProject(id) }) }
		table.reloadData()
		guard !choices.isEmpty else { return }
		let now = keep ? max(0, min(row, choices.count - 1)) : 0
		table.selectRowIndexes([now], byExtendingSelection: false)
		table.scrollRowToVisible(now)
	}

	// MARK: Typing

	private var focused: NSTextField? { (window.firstResponder as? NSTextView)?.delegate as? NSTextField }
	func controlTextDidChange(_ n: Notification) {
		guard let f = n.object as? NSTextField, let id = current else { return }
		if f === search { return find(keep: false) }
		(f as? DayField)?.explain()
		guard let key = fields.first(where: { $0.field === f })?.key else { return }
		typed[id, default: Typed()].text[key] = f.stringValue
		journal()
	}
	@objc private func priorityChosen() { if let id = current { typed[id, default: Typed()].priority = Priority.allCases[priority.indexOfSelectedItem] } }
	/// Titles and dates typed here are kept on disk until they are saved or the task is dealt with another way.
	private func journal() {
		let all = typed.sorted { $0.key < $1.key }.compactMap { id, t -> String? in
			guard !t.text.isEmpty else { return nil }
			return (t.text["Title"] == nil ? ["Title: \(actions.task(id)?.text ?? "")"] : []).joined() + t.text.sorted { $0.key < $1.key }.map { "\n\($0.key): \($0.value)" }.joined()
		}
		AppModel.shared.journal.set("process", all.isEmpty ? nil : .init(title: "Typed in Process Inbox", text: all.joined(separator: "\n").trimmingCharacters(in: .newlines)))
	}
	private func forget(_ id: TaskID) { typed[id] = nil; journal() }

	/// What was changed, or nil if a date can't be read.
	private func changes(_ id: TaskID) -> TaskChanges? {
		var c = TaskChanges()
		guard let task = actions.task(id), let t = typed[id] else { return c }
		if let s = t.text["Title"]?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s != task.text { c.text = s }
		if let s = t.text["Repeat"]?.trimmingCharacters(in: .whitespacesAndNewlines), s != task.recurrence ?? "" { c.recurrence = .some(s.isEmpty ? nil : s) }
		if let p = t.priority, p != task.priority { c.priority = p }
		for f in [start, due, scheduled] where f.isChanged {
			let day: String?
			switch f.input {
			case .day(let d): day = d
			case .none: day = nil
			case .unreadable: NSSound.beep(); window.makeFirstResponder(f); return nil
			}
			if f === start { c.start = .some(day) } else if f === due { c.due = .some(day) } else { c.scheduled = .some(day) }
		}
		return c
	}

	private func key(_ e: NSEvent) -> Bool {
		guard (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
		let shortcut = Shortcut(e)
		if shortcut == Shortcut(kVK_Escape, []) || shortcut == Shortcut(kVK_ANSI_W, .command) { close(); return true }
		// ↩ finishes the title. It must not move the task too.
		if shortcut.flags.isEmpty, focused === name, [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(e.keyCode)) { window.makeFirstResponder(search); return true }
		if shortcut == Shortcut(kVK_ANSI_Z, .command), focused?.stringValue.isEmpty != false { actions.undo(); return true }
		if let a = AppModel.shared.preferences.processAction(for: shortcut) {
			// ⌘↩ goes to the details, and from there it is done with them.
			run(a == .edit && [start, due, scheduled, recurrence].contains(focused) ? .move : a)
			return true
		}
		if focused === search, shortcut.flags.isEmpty, [kVK_DownArrow, kVK_UpArrow].contains(Int(e.keyCode)), !choices.isEmpty {
			let row = max(0, min(choices.count - 1, table.selectedRow + (Int(e.keyCode) == kVK_DownArrow ? 1 : -1)))
			table.selectRowIndexes([row], byExtendingSelection: false)
			table.scrollRowToVisible(row)
			return true
		}
		return false
	}

	// MARK: Doing

	@objc private func pressed(_ b: NSButton) { if let a = b.identifier.flatMap({ ProcessAction(rawValue: $0.rawValue) }) { run(a) } }
	@objc private func doubleClicked() { if table.clickedRow >= 0 { run(.move) } }

	func run(_ a: ProcessAction) {
		guard let id = current else { return }
		switch a {
		case .move:
			guard choices.indices.contains(table.selectedRow) else { return NSSound.beep() }
			choices[table.selectedRow].pick()
		case .edit: window.makeFirstResponder(due)
		case .newProject: turnIntoProject(id)
		case .addToNewProject: addToNewProject(id)
		case .skip:
			skipped.insert(id)
			forget(id)
			refresh()
		case .complete: Ask.closing([id], "Complete") { [self] in forget(id); actions.complete([id]) }
		case .cancel: Ask.closing([id], "Cancel") { [self] in if actions.offline == nil { forget(id) }; actions.cancel([id]) }
		case .delete: Ask.deleting([id]) { [self] ids in
			start(id)
			actions.delete(ids) { [self] in finish(id, true) }
		}
		}
	}
	/// On to the next one. This one comes back, with what was typed, if it can't be done.
	private func start(_ id: TaskID) { handled.insert(id); refresh() }
	private func finish(_ id: TaskID, _ ok: Bool) {
		handled.remove(id)
		if ok { forget(id) }
		if observer != nil { refresh() }
	}
	private func file(_ id: TaskID, to spot: Spot) {
		guard let c = changes(id) else { return }
		start(id)
		actions.file(id, c, to: spot) { [self] in finish(id, $0) }
	}
	private func typedName(_ id: TaskID) -> String {
		let t = typed[id]?.text["Title"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		return t.isEmpty ? actions.task(id)?.text ?? "" : t
	}
	private func turnIntoProject(_ id: TaskID) {
		guard var c = changes(id) else { return }
		// The title becomes the project's name instead.
		c.text = nil
		ProjectForm.open(over: window, name: typedName(id), button: "Turn into Project") { [self] f in
			start(id)
			actions.file(id, c, to: nil) { [self] ok in
				guard ok else { return finish(id, false) }
				AppModel.shared.projects.turnIntoProject(id, name: f.name, status: f.status, area: f.area, parent: f.parent, sequential: f.sequential) { [self] in finish(id, $0 != nil) }
			}
		}
	}
	private func addToNewProject(_ id: TaskID) {
		guard let c = changes(id) else { return }
		ProjectForm.open(over: window, name: "", button: "Add to New Project") { [self] f in
			start(id)
			AppModel.shared.projects.create(f.name, area: f.area, parent: f.parent, status: f.status, sequential: f.sequential) { [self] path in
				guard let path else { return finish(id, false) }
				actions.file(id, c, to: .project(path)) { [self] in finish(id, $0) }
			}
		}
	}

	func numberOfRows(in tableView: NSTableView) -> Int { choices.count }
	func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? { SuggestionList.view(choices[row]) }
}
