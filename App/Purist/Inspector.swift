import AppKit
import PuristCore

/// A date field: takes what quick add takes, and shows what it means while typing.
final class DayField: NSTextField {
	let name: String
	let label = NSTextField(labelWithString: "")
	private(set) var shown = ""
	/// Where something else already names the field: the label only says what is being typed, and hides otherwise.
	var bare = false { didSet { explain() } }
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
		label.stringValue = bare ? "" : name
		label.isHidden = bare && !isChanged
		guard isChanged else { return }
		let meaning: String
		switch input {
		case .day(let d): meaning = Day.short(d, today: Day.today(), weekday: true)
		case .none: meaning = "none"
		case .unreadable: meaning = "not a date"; label.textColor = .systemRed
		}
		label.stringValue = bare ? meaning : "\(name): \(meaning)"
	}
}

/// The buttons that go with a date field: clear and a calendar beside it, and quick changes under it.
@MainActor
final class DayButtons: NSObject {
	let field: DayField
	let calendar = NSButton()
	let quick = NSStackView()
	let clear = NSButton()
	private var changes: [(button: NSButton, change: () -> DayChange)] = []
	var onChange: ((DayChange) -> Void)?, onCalendar: (() -> Void)?
	/// Whether there is a date to clear.
	var hasDay = false { didSet { enable() } }

	init(_ field: DayField) {
		self.field = field
		super.init()
		func add(_ title: String, _ help: String, _ change: @escaping () -> DayChange) {
			let b = NSButton()
			b.title = title
			b.bezelStyle = .accessoryBarAction
			b.controlSize = .small
			b.font = .systemFont(ofSize: 10)
			b.toolTip = help
			b.setAccessibilityLabel("\(field.name): \(help)")
			b.target = self
			b.action = #selector(pressed)
			// The fields keep the keyboard, and Tab goes from one to the next.
			b.refusesFirstResponder = true
			changes.append((b, change))
			quick.addArrangedSubview(b)
		}
		add("Today", "Today") { .set(Day.today()) }
		add("+1d", "Add a day") { .addDay }
		add("+1w", "Add a week") { .addWeek }
		add("+1m", "Add a month") { .addMonth }
		quick.spacing = 3
		quick.distribution = .fillProportionally
		clear.title = "Clear"
		changes.append((clear, { .clear }))
		for (b, symbol, help, action) in [(clear, "xmark.circle.fill", "Clear the date", #selector(pressed)), (calendar, "calendar", "Choose a day", #selector(calendarPressed))] {
			b.image = Icons.symbol(symbol, help)
			b.imagePosition = .imageOnly
			b.isBordered = false
			b.toolTip = help
			b.setAccessibilityLabel("\(field.name): \(help)")
			b.target = self
			b.action = action
			b.refusesFirstResponder = true
		}
		clear.contentTintColor = .tertiaryLabelColor
	}
	func enable() {
		for b in changes.map(\.button) + [calendar] { b.isEnabled = field.isEnabled }
		clear.isHidden = !field.isEnabled || !hasDay
	}
	func press(_ title: String) { changes.first { $0.button.title == title }?.button.performClick(nil) }
	@objc private func pressed(_ sender: NSButton) { if let c = changes.first(where: { $0.button === sender }) { onChange?(c.change()) } }
	@objc private func calendarPressed() { onCalendar?() }
}

/// A line of the inspector: what it is on the left, the field on the right, and perhaps something under the field.
private final class InspectorRow: NSStackView {
	convenience init(_ title: String, _ field: NSView, _ under: NSView...) {
		let label = NSTextField(labelWithString: title)
		label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
		label.textColor = .secondaryLabelColor
		label.alignment = .right
		label.widthAnchor.constraint(equalToConstant: 64).isActive = true
		let right = NSStackView(views: [field] + under)
		right.orientation = .vertical
		right.alignment = .leading
		right.spacing = 3
		right.detachesHiddenViews = true
		for v in right.arrangedSubviews { v.widthAnchor.constraint(equalTo: right.widthAnchor).isActive = true }
		self.init(views: [label, right])
		spacing = 8
		alignment = .top
		// To the edge, or each field is only as wide as what is in it.
		right.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
		label.firstBaselineAnchor.constraint(equalTo: field.firstBaselineAnchor).isActive = true
	}
}

/// The panel down the right side: the selected tasks, or the project.
@MainActor
final class Inspector: NSViewController, NSTextFieldDelegate, NSTextViewDelegate {
	enum Subject: Equatable { case nothing, tasks([TaskID]), project(String) }
	private(set) var subject = Subject.nothing
	private var actions: Actions { AppModel.shared.actions }
	private var journal: Journal { AppModel.shared.journal }
	private var store: Store { AppModel.shared.store }

	let name = NSTextField(), place = TabButton(), go = NSButton()
	let priority = TabPopUp(), due = DayField("Due"), start = DayField("Start"), scheduled = DayField("Scheduled"), recurrence = NSTextField()
	private(set) lazy var dayButtons = [start, due, scheduled].map(DayButtons.init)
	private(set) var popover: NSPopover?
	let note = NoteView()
	private let noteScroll = NSScrollView(), noteLabel = NSTextField(labelWithString: "Note")
	let status = TabPopUp(), sequential = TabButton(), area = TabPopUp(), parentProject = TabButton()
	private let nothing = NSTextField(labelWithString: "Nothing selected")
	private var form: NSStackView!
	private var taskOnly: [NSView] = [], projectOnly: [NSView] = []
	/// The text each field started from, so only what a person changed is sent.
	private var nameWas = "", recurrenceWas = "", noteWas = ""

	var onGo: ((Route) -> Void)?
	var onMove: (() -> Void)?
	var onChooseParent: ((String) -> Void)?
	/// Done with a field: back to the list.
	var onLeave: (() -> Void)?

	override func loadView() {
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

		name.font = .systemFont(ofSize: 15, weight: .semibold)
		name.cell?.lineBreakMode = .byTruncatingTail
		for f in [due, start, scheduled] { f.bare = true }
		for c in [name, place, priority, recurrence, status, area, parentProject, due, start, scheduled] as [NSControl] { c.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }

		func dayRow(_ b: DayButtons) -> InspectorRow {
			b.onChange = { [weak self] in self?.change(b.field, $0) }
			b.onCalendar = { [weak self] in self?.openCalendar(b) }
			b.field.setContentHuggingPriority(.init(1), for: .horizontal)
			let line = NSStackView(views: [b.field, b.clear, b.calendar])
			line.spacing = 6
			return InspectorRow(b.field.name, line, b.field.label, b.quick)
		}
		let where_ = NSStackView(views: [place, go])
		place.setContentHuggingPriority(.init(1), for: .horizontal)
		// In the order they are read, which is also the order Tab takes.
		let whereRow = InspectorRow("Project", where_), statusRow = InspectorRow("Status", status)
		let startRow = dayRow(dayButtons[0]), dueRow = dayRow(dayButtons[1])
		let scheduledRow = dayRow(dayButtons[2]), repeatRow = InspectorRow("Repeat", recurrence)
		let priorityRow = InspectorRow("Priority", priority), orderRow = InspectorRow("Order", sequential)
		let areaRow = InspectorRow("Area", area), parentRow = InspectorRow("Parent", parentProject)
		form = NSStackView(views: [name, whereRow, statusRow, startRow, dueRow, scheduledRow, repeatRow, priorityRow, orderRow, areaRow, parentRow])
		form.orientation = .vertical
		form.alignment = .leading
		form.spacing = 8
		form.setCustomSpacing(14, after: name)
		form.detachesHiddenViews = true
		for v in form.arrangedSubviews { v.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true }
		taskOnly = [whereRow, scheduledRow, repeatRow, priorityRow, noteLabel, noteScroll]
		projectOnly = [statusRow, orderRow, areaRow, parentRow]
		nothing.textColor = .tertiaryLabelColor
		let root = NSView()
		for v in [form!, noteLabel, noteScroll, nothing] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
		// The window runs under the toolbar, so the top is the safe area's.
		let top = root.safeAreaLayoutGuide.topAnchor
		// The note takes what is left, and gives way first in a very short window.
		let tall = noteScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 80)
		tall.priority = .defaultLow
		NSLayoutConstraint.activate([
			form.topAnchor.constraint(equalTo: top, constant: 12), form.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12), form.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
			noteLabel.topAnchor.constraint(equalTo: form.bottomAnchor, constant: 14), noteLabel.leadingAnchor.constraint(equalTo: form.leadingAnchor),
			noteScroll.topAnchor.constraint(equalTo: noteLabel.bottomAnchor, constant: 4), noteScroll.leadingAnchor.constraint(equalTo: form.leadingAnchor), noteScroll.trailingAnchor.constraint(equalTo: form.trailingAnchor),
			noteScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12), tall,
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
		if !same { leaveField(); popover?.close() }
		subject = new
		let busy = same ? editing : nil
		var tasks: [PuristTask] = [], project: Project?
		switch new {
		case .nothing: break
		case .tasks(let ids): tasks = ids.compactMap(actions.task)
		case .project(let path): project = store.snapshot?.project(path)
		}
		form.isHidden = tasks.isEmpty && project == nil
		nothing.isHidden = !form.isHidden
		taskOnly.forEach { $0.isHidden = tasks.isEmpty }
		projectOnly.forEach { $0.isHidden = project == nil }
		if !tasks.isEmpty { fill(tasks, busy) } else if let project { fill(project, busy) }
		dayButtons.forEach { $0.enable() }
	}

	private func setDay(_ f: DayField, _ days: [String?], _ busy: NSView?) {
		dayButtons.first { $0.field === f }?.hasDay = days.contains { $0 != nil }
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

	// MARK: Date buttons

	/// A button beside a date. Anything being typed is saved first, unless this replaces it.
	func change(_ f: DayField, _ change: DayChange) {
		let wasTyping = editing != nil
		if f.isChanged, !change.counts || f.input == .unreadable {
			f.set(f.shown, placeholder: f.placeholderString ?? "")
			f.currentEditor()?.string = f.stringValue
		}
		leaveField()
		switch subject {
		case .nothing: break
		case .tasks(let ids): actions.change(f === due ? .due : f === start ? .start : .scheduled, of: ids, change)
		case .project(let path):
			guard let p = store.snapshot?.project(path) else { break }
			let was = f === due ? p.due : p.start, now = change.apply(to: was, today: Day.today())
			if now != was { AppModel.shared.projects.update(path, [f === due ? "due" : "start": now.json]) }
		}
		if wasTyping { onLeave?() }
	}
	/// The day every selected task has, if they agree.
	private func day(_ f: DayField) -> String? {
		let all: Set<String?> = switch subject {
		case .nothing: []
		case .tasks(let ids): Set(ids.compactMap(actions.task).map { f === due ? $0.due : f === start ? $0.start : $0.scheduled })
		case .project(let path): [f === due ? store.snapshot?.project(path)?.due : store.snapshot?.project(path)?.start]
		}
		return all.count == 1 ? all.first! : nil
	}
	func makeCalendar(_ f: DayField) -> CalendarView {
		CalendarView(chosen: day(f), today: Day.today()) { [weak self] day in
			self?.popover?.close()
			self?.change(f, .set(day))
		}
	}
	private func openCalendar(_ b: DayButtons) {
		// Pressing the button again puts it away.
		if let popover, popover.isShown { return popover.close() }
		let content = NSViewController(), p = NSPopover(), calendar = makeCalendar(b.field)
		content.view = calendar
		p.contentViewController = content
		p.behavior = .transient
		popover = p
		p.show(relativeTo: b.calendar.bounds, of: b.calendar, preferredEdge: .minX)
		calendar.window?.makeFirstResponder(calendar)
	}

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
		case .tasks: [name, place, start, due, scheduled, recurrence, priority, note]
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
