import AppKit
import PuristCore

/// A date field: takes what quick add takes, and shows what it means while typing.
final class DayField: NSTextField {
	let name: String
	let label = NSTextField(labelWithString: "")
	private(set) var shown = ""
	init(_ name: String) {
		self.name = name
		super.init(frame: .zero)
		isBezeled = true
		bezelStyle = .roundedBezel
		isEditable = true
		cell?.isScrollable = true
		cell?.usesSingleLineMode = true
		label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
		label.lineBreakMode = .byTruncatingTail
		setAccessibilityLabel(name)
		explain()
	}
	required init?(coder: NSCoder) { fatalError() }
	var isChanged: Bool { stringValue != shown }
	var input: DateInput { DateInput(stringValue, today: Day.today()) }
	func set(_ text: String, placeholder: String = "") {
		shown = text
		stringValue = text
		placeholderString = placeholder
		explain()
	}
	func explain() {
		label.textColor = .secondaryLabelColor
		label.stringValue = name
		guard isChanged else { return }
		switch input {
		case .day(let d): label.stringValue = "\(name): \(Day.short(d, today: Day.today(), weekday: true))"
		case .none: label.stringValue = "\(name): none"
		case .unreadable: label.stringValue = "\(name): not a date"; label.textColor = .systemRed
		}
	}
}

/// The panel along the bottom: the selected tasks, or the project.
@MainActor
final class Inspector: NSViewController, NSTextFieldDelegate, NSTextViewDelegate {
	enum Subject: Equatable { case nothing, tasks([TaskID]), project(String) }
	private(set) var subject = Subject.nothing
	private var actions: Actions { AppModel.shared.actions }
	private var journal: Journal { AppModel.shared.journal }
	private var store: Store { AppModel.shared.store }

	let name = NSTextField(), place = TabButton(), go = NSButton()
	let priority = TabPopUp(), due = DayField("Due"), start = DayField("Start"), scheduled = DayField("Scheduled"), recurrence = NSTextField()
	let note = NoteView()
	private let noteScroll = NSScrollView(), noteLabel = NSTextField(labelWithString: "Note")
	let status = TabPopUp(), sequential = TabButton(), area = TabPopUp(), parentProject = TabButton()
	private let nothing = NSTextField(labelWithString: "Nothing selected")
	private var stack: NSStackView!
	private var taskOnly: [NSView] = [], projectOnly: [NSView] = []
	/// The text each field started from, so only what a person changed is sent.
	private var nameWas = "", recurrenceWas = "", noteWas = ""

	var onGo: ((Route) -> Void)?
	var onMove: (() -> Void)?
	var onChooseParent: ((String) -> Void)?
	/// Done with a field: back to the list.
	var onLeave: (() -> Void)?

	override func loadView() {
		func small(_ s: String) -> NSTextField { let l = NSTextField(labelWithString: s); l.font = .systemFont(ofSize: NSFont.smallSystemFontSize); l.textColor = .secondaryLabelColor; return l }
		func column(_ label: NSTextField, _ f: NSView) -> NSStackView {
			let s = NSStackView(views: [label, f])
			s.orientation = .vertical
			s.alignment = .leading
			s.spacing = 3
			f.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true
			return s
		}
		for f in [name, recurrence] { f.isBezeled = true; f.bezelStyle = .roundedBezel; f.cell?.isScrollable = true; f.cell?.usesSingleLineMode = true }
		for f in [name, due, start, scheduled, recurrence] { f.delegate = self }
		name.setAccessibilityLabel("Title")
		recurrence.setAccessibilityLabel("Repeat")
		for b in [place, parentProject] { b.bezelStyle = .push; b.imagePosition = .imageLeading; b.lineBreakMode = .byTruncatingTail; b.target = self; b.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
		place.action = #selector(movePressed)
		place.setAccessibilityLabel("Project")
		parentProject.action = #selector(parentPressed)
		parentProject.setAccessibilityLabel("Parent project")
		go.image = Icons.symbol("arrow.right.circle", "Go to project")
		go.isBordered = false
		go.toolTip = "Go to project"
		go.target = self
		go.action = #selector(goPressed)
		priority.addItems(withTitles: Priority.allCases.map { $0 == .none ? "No priority" : $0.title })
		priority.target = self
		priority.action = #selector(priorityChosen)
		priority.setAccessibilityLabel("Priority")
		status.target = self
		status.action = #selector(statusChosen)
		status.setAccessibilityLabel("Status")
		area.target = self
		area.action = #selector(areaChosen)
		area.setAccessibilityLabel("Area")
		sequential.setButtonType(.switch)
		sequential.title = "Sequential"
		sequential.target = self
		sequential.action = #selector(sequentialToggled)

		note.delegate = self
		note.font = .systemFont(ofSize: NSFont.systemFontSize)
		note.isRichText = false
		note.allowsUndo = true
		note.isAutomaticQuoteSubstitutionEnabled = false
		note.isAutomaticDashSubstitutionEnabled = false
		note.isVerticallyResizable = true
		note.autoresizingMask = [.width]
		note.textContainer?.widthTracksTextView = true
		note.setAccessibilityLabel("Note")
		noteScroll.documentView = note
		noteScroll.hasVerticalScroller = true
		noteScroll.borderType = .bezelBorder
		noteLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
		noteLabel.textColor = .secondaryLabelColor

		let where_ = NSStackView(views: [place, go])
		let priorityColumn = column(small("Priority"), priority), repeatColumn = column(small("Repeat"), recurrence), scheduledColumn = column(scheduled.label, scheduled)
		let statusColumn = column(small("Status"), status), areaColumn = column(small("Area"), area), parentColumn = column(small("Parent"), parentProject), orderColumn = column(small("Order of tasks"), sequential)
		let whereColumn = column(small("Project"), where_)
		let titleColumn = column(small("Title"), name)
		titleColumn.setHuggingPriority(.init(1), for: .horizontal)
		name.setContentHuggingPriority(.init(1), for: .horizontal)
		let top = NSStackView(views: [titleColumn, whereColumn])
		top.distribution = .fill
		top.spacing = 10
		whereColumn.widthAnchor.constraint(equalToConstant: 200).isActive = true
		let middle = NSStackView(views: [priorityColumn, statusColumn, column(start.label, start), column(due.label, due), scheduledColumn, repeatColumn, orderColumn, areaColumn, parentColumn])
		middle.distribution = .fillEqually
		middle.spacing = 8
		let left = NSStackView(views: [top, middle])
		left.orientation = .vertical
		left.alignment = .leading
		left.spacing = 8
		for v in [top, middle] { v.widthAnchor.constraint(equalTo: left.widthAnchor).isActive = true }
		let right = NSStackView(views: [noteLabel, noteScroll])
		right.orientation = .vertical
		right.alignment = .leading
		right.spacing = 3
		noteScroll.widthAnchor.constraint(equalTo: right.widthAnchor).isActive = true
		right.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
		stack = NSStackView(views: [left, right])
		stack.alignment = .top
		stack.spacing = 14
		stack.detachesHiddenViews = true
		stack.translatesAutoresizingMaskIntoConstraints = false
		let share = right.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.28)
		share.priority = .defaultHigh
		share.isActive = true
		noteScroll.heightAnchor.constraint(equalToConstant: 82).isActive = true
		taskOnly = [whereColumn, priorityColumn, scheduledColumn, repeatColumn, right]
		projectOnly = [statusColumn, orderColumn, areaColumn, parentColumn]
		nothing.textColor = .tertiaryLabelColor
		nothing.translatesAutoresizingMaskIntoConstraints = false
		let line = NSBox()
		line.boxType = .separator
		line.translatesAutoresizingMaskIntoConstraints = false
		let root = NSView()
		for v in [line, stack!, nothing] { root.addSubview(v) }
		NSLayoutConstraint.activate([
			root.heightAnchor.constraint(equalToConstant: 128),
			line.topAnchor.constraint(equalTo: root.topAnchor), line.leadingAnchor.constraint(equalTo: root.leadingAnchor), line.trailingAnchor.constraint(equalTo: root.trailingAnchor),
			stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 10), stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16), stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
			nothing.centerXAnchor.constraint(equalTo: root.centerXAnchor), nothing.centerYAnchor.constraint(equalTo: root.centerYAnchor),
		])
		view = root
	}

	// MARK: Showing

	private var editing: NSView? {
		guard let r = view.window?.firstResponder else { return nil }
		if r === note { return note }
		if let t = r as? NSTextView, t.isFieldEditor, let f = t.delegate as? NSTextField, f.isDescendant(of: view) { return f }
		return nil
	}

	/// Fills in the fields, except one that is being typed in.
	func show(_ new: Subject) {
		let same = new == subject
		if !same { leaveField() }
		subject = new
		let busy = same ? editing : nil
		var tasks: [PuristTask] = [], project: Project?
		switch new {
		case .nothing: break
		case .tasks(let ids): tasks = ids.compactMap(actions.task)
		case .project(let path): project = store.snapshot?.project(path)
		}
		stack.isHidden = tasks.isEmpty && project == nil
		nothing.isHidden = !stack.isHidden
		taskOnly.forEach { $0.isHidden = tasks.isEmpty }
		projectOnly.forEach { $0.isHidden = project == nil }
		if !tasks.isEmpty { fill(tasks, busy) } else if let project { fill(project, busy) }
	}

	private func setDay(_ f: DayField, _ days: [String?], _ busy: NSView?) {
		guard f !== busy else { return }
		let all = Set(days)
		f.set(all.count == 1 ? days[0].map { Day.relative($0, today: Day.today()) } ?? "" : "", placeholder: all.count > 1 ? "Multiple" : "")
	}

	private func fill(_ tasks: [PuristTask], _ busy: NSView?) {
		let one = tasks.count == 1 ? tasks[0] : nil
		let closed: Bool = { if case .tasks(let ids) = subject { return ids.allSatisfy { store.closed[$0] != nil } }; return false }()
		if busy !== name { nameWas = one?.text ?? ""; name.stringValue = nameWas; name.placeholderString = one == nil ? "\(tasks.count) tasks" : "" }
		if busy !== note { noteWas = one?.notesText ?? ""; if note.string != noteWas { note.string = noteWas; note.undoManager?.removeAllActions(withTarget: note.textStorage as Any) } }
		let rules = Set(tasks.map { $0.recurrence ?? "" })
		if busy !== recurrence { recurrenceWas = rules.count == 1 ? rules.first! : ""; recurrence.stringValue = recurrenceWas; recurrence.placeholderString = rules.count > 1 ? "Multiple" : "every week" }
		setDay(due, tasks.map(\.due), busy)
		setDay(start, tasks.map(\.start), busy)
		setDay(scheduled, tasks.map(\.scheduled), busy)
		let levels = Set(tasks.map(\.priority))
		priority.select(levels.count == 1 ? priority.item(at: Priority.allCases.firstIndex(of: levels.first!)!) : nil)
		if levels.count > 1 { priority.setTitle("Multiple") }
		let paths = Set(tasks.map(\.ref.path))
		place.title = paths.count > 1 ? "Multiple" : placeName(paths.first!)
		go.isEnabled = paths.count == 1
		name.isEnabled = one != nil && !closed
		note.isEditable = one != nil && !closed
		noteScroll.alphaValue = note.isEditable ? 1 : 0.5
		for c in [due, start, scheduled, recurrence, priority, place] as [NSControl] { c.isEnabled = !closed }
	}
	private func placeName(_ path: String) -> String {
		path == store.snapshot?.settings.inboxFile ? "Inbox" : store.snapshot?.project(path)?.name ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
	}

	private func fill(_ p: Project, _ busy: NSView?) {
		if busy !== name { nameWas = p.name; name.stringValue = p.name; name.isEnabled = true }
		setDay(due, [p.due], busy)
		setDay(start, [p.start], busy)
		due.isEnabled = true
		start.isEnabled = true
		func choices(_ b: NSPopUpButton, _ all: [String], _ now: String, none: String?) {
			b.removeAllItems()
			if let none { b.addItem(withTitle: none) }
			b.addItems(withTitles: all + (now.isEmpty || all.contains(now) ? [] : [now]))
			b.selectItem(withTitle: now.isEmpty ? none ?? "" : now)
		}
		choices(status, store.snapshot?.projectOptions.statuses ?? [], p.status, none: p.status.isEmpty ? "None" : nil)
		choices(area, store.snapshot?.projectOptions.areas ?? [], p.area ?? "", none: "No area")
		sequential.state = p.sequential ? .on : .off
		parentProject.title = p.parentPath.flatMap { store.snapshot?.project($0)?.name } ?? "None"
	}

	// MARK: Changing

	private func days(_ f: DayField) -> String?? {
		guard f.isChanged else { return nil }
		switch f.input {
		case .day(let d): return .some(d)
		case .none: return .some(nil)
		case .unreadable: return nil
		}
	}

	/// Sends what was changed in a field.
	private func save(_ f: NSView) {
		switch subject {
		case .nothing: return
		case .tasks(let ids):
			var c = TaskChanges()
			var notes: (new: String, old: String)?
			switch f {
			case name:
				let text = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
				if text.isEmpty { name.stringValue = nameWas } else if text != nameWas { c.text = text; nameWas = text }
			case due: c.due = days(due)
			case start: c.start = days(start)
			case scheduled: c.scheduled = days(scheduled)
			case recurrence:
				let rule = recurrence.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
				if rule != recurrenceWas { c.recurrence = .some(rule.isEmpty ? nil : rule); recurrenceWas = rule }
			case note: if note.string != noteWas { notes = (note.string, noteWas); noteWas = note.string }
			default: break
			}
			if let d = f as? DayField, d.isChanged { let v = d.input.day; d.set(v.map { Day.relative($0, today: Day.today()) } ?? "") }
			if !c.isEmpty || notes != nil { actions.edit(ids, c, notes: notes) }
		case .project(let path):
			switch f {
			case name:
				let text = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
				if text.isEmpty { name.stringValue = nameWas } else if text != nameWas { nameWas = text; AppModel.shared.projects.rename(path, to: text) }
			case due, start:
				let d = f as! DayField
				if let v = days(d) { AppModel.shared.projects.update(path, [d === due ? "due" : "start": v.json]); d.set(v.map { Day.relative($0, today: Day.today()) } ?? "") }
			default: break
			}
		}
		journal.set("inspector", nil)
	}
	private func leaveField() { if let f = editing { save(f); view.window?.makeFirstResponder(nil) } }

	@objc private func priorityChosen() { if case .tasks(let ids) = subject { actions.edit(ids, TaskChanges(priority: Priority.allCases[priority.indexOfSelectedItem])) } }
	@objc private func movePressed() { onMove?() }
	@objc private func goPressed() {
		guard case .tasks(let ids) = subject, let path = ids.first.flatMap(actions.task)?.ref.path else { return }
		onGo?(path == store.snapshot?.settings.inboxFile ? .inbox : .project(path))
	}
	private func update(_ changes: [String: JSONValue]) { if case .project(let path) = subject { AppModel.shared.projects.update(path, changes) } }
	@objc private func statusChosen() { update(["status": .string(status.titleOfSelectedItem ?? "")]) }
	@objc private func areaChosen() { update(["area": area.indexOfSelectedItem == 0 ? .null : .string(area.titleOfSelectedItem ?? "")]) }
	@objc private func sequentialToggled() { update(["sequential": .bool(sequential.state == .on)]) }
	@objc private func parentPressed() { if case .project(let path) = subject { onChooseParent?(path) } }

	// MARK: Fields

	/// In Tab order.
	var fields: [NSView] {
		let all: [NSView] = switch subject {
		case .nothing: []
		case .tasks: [name, place, priority, start, due, scheduled, recurrence, note]
		case .project: [name, status, start, due, sequential, area, parentProject]
		}
		return all.filter { ($0 as? NSControl)?.isEnabled ?? note.isEditable }
	}
	func focus(_ f: NSView) {
		guard fields.contains(f) else { return NSSound.beep() }
		view.window?.makeFirstResponder(f)
		if f === note { note.selectedRange = NSRange(location: (note.string as NSString).length, length: 0) }
	}
	/// The field that has the keyboard, if any.
	var focused: NSView? {
		if let e = editing { return e }
		guard let v = view.window?.firstResponder as? NSView, v.isDescendant(of: view) else { return nil }
		return v
	}

	func controlTextDidChange(_ n: Notification) {
		guard let f = n.object as? NSTextField else { return }
		(f as? DayField)?.explain()
		journal.set("inspector", .init(title: "\(f.accessibilityLabel() ?? "") of “\(nameWas)”", text: f.stringValue))
	}
	func control(_ control: NSControl, textShouldEndEditing editor: NSText) -> Bool {
		if let d = control as? DayField, d.isChanged, d.input == .unreadable { NSSound.beep(); return false }
		return true
	}
	func controlTextDidEndEditing(_ n: Notification) { if let f = n.object as? NSTextField { save(f) } }
	func control(_ control: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
		switch s {
		case #selector(NSResponder.insertNewline(_:)):
			onLeave?()
			return true
		case #selector(NSResponder.cancelOperation(_:)):
			switch control {
			case let d as DayField: d.set(d.shown, placeholder: d.placeholderString ?? "")
			case name: name.stringValue = nameWas
			default: recurrence.stringValue = recurrenceWas
			}
			textView.string = control.stringValue
			onLeave?()
			return true
		default: return false
		}
	}
	func textDidChange(_ n: Notification) { journal.set("inspector", .init(title: "Note of “\(nameWas)”", text: note.string)) }
	func textDidEndEditing(_ n: Notification) { save(note) }
	func textView(_ t: NSTextView, doCommandBy s: Selector) -> Bool {
		if s == #selector(NSResponder.cancelOperation(_:)) { onLeave?(); return true }
		return false
	}
}
