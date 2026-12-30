import AppKit
import Carbon.HIToolbox
import PuristCore

/// Buttons and menus that Tab reaches whatever the system's keyboard setting is.
final class TabButton: NSButton {
	override var acceptsFirstResponder: Bool { isEnabled }
	override var canBecomeKeyView: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }
}
final class TabPopUp: NSPopUpButton {
	override var acceptsFirstResponder: Bool { isEnabled }
	override var canBecomeKeyView: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }
}
/// A note field that Tab leaves.
final class NoteView: NSTextView {
	override func insertTab(_ sender: Any?) { window?.selectKeyView(following: self) }
	override func insertBacktab(_ sender: Any?) { window?.selectKeyView(preceding: self) }
}

/// The floating window. It takes the keyboard without making the app active.
final class QuickAddWindow: NSPanel {
	var onKey: ((NSEvent) -> Bool)?
	override var canBecomeKey: Bool { true }
	override var canBecomeMain: Bool { false }
	override func sendEvent(_ event: NSEvent) {
		if event.type == .keyDown, onKey?(event) == true { return }
		super.sendEvent(event)
	}
	/// Keys with ⌘ come here first, before the menu.
	override func performKeyEquivalent(with event: NSEvent) -> Bool { onKey?(event) == true || super.performKeyEquivalent(with: event) }
}

@MainActor
final class QuickAddPanel: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSTextViewDelegate, NSTableViewDataSource, NSTableViewDelegate {
	let window: QuickAddWindow
	private(set) var draft: Draft
	private let file: DraftFile
	private var model: AppModel { .shared }
	let suggestions = SuggestionList()

	let text = NSTextField(), project = NSTextField(), recurrence = NSTextField()
	let start = NSTextField(), due = NSTextField(), scheduled = NSTextField()
	let note = NoteView()
	private let noteScroll = NSScrollView()
	let priority = TabPopUp(), heading = TabPopUp(), flag = TabButton()
	let addButton = NSButton()
	private let startDay = QuickAddPanel.small(), dueDay = QuickAddPanel.small(), scheduledDay = QuickAddPanel.small()
	let message = QuickAddPanel.small()
	private let stackTable = TaskTable(), stackScroll = NSScrollView()
	private var stackHeight: NSLayoutConstraint!
	private let border = NSBox()
	private var headingRow: NSView!
	private var headings: [Heading] = []
	/// Why Purist can't be reached, while it can't.
	private(set) var health: String?
	private var healthCheck: Task<Void, Never>?
	/// Nothing has been typed since it opened, so ⌘Z brings back what was discarded.
	private var untouched = true
	private var filling = false
	private var saveFailed = false
	private var priorities: [Priority] { Priority.allCases }

	private static func small() -> NSTextField {
		let l = NSTextField(labelWithString: "")
		l.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
		l.textColor = .secondaryLabelColor
		l.lineBreakMode = .byTruncatingTail
		return l
	}

	init(file: DraftFile, alreadySent: Set<UUID>) {
		self.file = file
		draft = file.load()
		draft.drop(alreadySent)
		window = QuickAddWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
		super.init()
		window.title = "Quick Add"
		window.titleVisibility = .hidden
		window.titlebarAppearsTransparent = true
		for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(b)?.isHidden = true }
		window.isMovableByWindowBackground = true
		window.isFloatingPanel = true
		window.level = .floating
		window.hidesOnDeactivate = false
		// Showing any window that can hide brings a hidden app back, with its main window.
		window.canHide = false
		window.becomesKeyOnlyIfNeeded = false
		window.isReleasedWhenClosed = false
		window.animationBehavior = .none
		window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
		window.autorecalculatesKeyViewLoop = false
		window.delegate = self
		window.onKey = { [weak self] in self?.key($0) ?? false }
		build()
		fill()
	}

	// MARK: Layout

	private func build() {
		func field(_ f: NSTextField, _ placeholder: String, _ label: String) {
			f.placeholderString = placeholder
			f.setAccessibilityLabel(label)
			f.delegate = self
			f.bezelStyle = .roundedBezel
			f.cell?.usesSingleLineMode = true
			f.cell?.isScrollable = true
		}
		field(text, "Task", "Task")
		text.font = .systemFont(ofSize: 18)
		text.isBordered = false
		text.drawsBackground = false
		text.focusRingType = .none
		field(project, "Inbox", "Project")
		field(start, "", "Start date")
		field(due, "", "Due date")
		field(scheduled, "", "Scheduled date")
		field(recurrence, "every week", "Repeat")

		note.delegate = self
		note.font = .systemFont(ofSize: NSFont.systemFontSize)
		note.isRichText = false
		note.allowsUndo = true
		note.isAutomaticQuoteSubstitutionEnabled = false
		note.isAutomaticDashSubstitutionEnabled = false
		note.textContainerInset = NSSize(width: 2, height: 4)
		note.isVerticallyResizable = true
		note.autoresizingMask = [.width]
		note.textContainer?.widthTracksTextView = true
		note.setAccessibilityLabel("Note")
		noteScroll.documentView = note
		noteScroll.hasVerticalScroller = true
		noteScroll.borderType = .bezelBorder
		noteScroll.heightAnchor.constraint(equalToConstant: 58).isActive = true

		priority.addItems(withTitles: priorities.map { $0 == .none ? "No priority" : $0.title })
		priority.target = self
		priority.action = #selector(changedPriority)
		priority.setAccessibilityLabel("Priority")
		heading.target = self
		heading.action = #selector(changedHeading)
		heading.setAccessibilityLabel("Heading")
		flag.setButtonType(.switch)
		flag.title = "Flag"
		flag.toolTip = "Flag (⌘⇧L)"
		flag.target = self
		flag.action = #selector(toggleFlag)
		addButton.title = "Add"
		addButton.bezelStyle = .push
		addButton.toolTip = "Add everything (⌘↩). Stack this and start another with ⇧↩."
		addButton.target = self
		addButton.action = #selector(addAll)
		addButton.refusesFirstResponder = true

		stackTable.addTableColumn(NSTableColumn(identifier: .init("main")))
		stackTable.headerView = nil
		stackTable.style = .plain
		stackTable.rowHeight = 24
		stackTable.intercellSpacing = .zero
		stackTable.backgroundColor = .clear
		stackTable.dataSource = self
		stackTable.delegate = self
		stackTable.target = self
		stackTable.doubleAction = #selector(editSelected)
		stackTable.setAccessibilityLabel("Stacked tasks")
		stackScroll.documentView = stackTable
		stackScroll.hasVerticalScroller = true
		stackScroll.automaticallyAdjustsContentInsets = false
		stackScroll.drawsBackground = false
		stackHeight = stackScroll.heightAnchor.constraint(equalToConstant: 0)
		stackHeight.isActive = true

		func column(_ title: String, _ f: NSView, _ below: NSView? = nil) -> NSStackView {
			let label = Self.small()
			label.stringValue = title
			let s = NSStackView(views: [label, f] + (below.map { [$0] } ?? []))
			s.orientation = .vertical
			s.alignment = .leading
			s.spacing = 3
			for v in s.arrangedSubviews { v.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true }
			return s
		}
		let dates = NSStackView(views: [column("Start", start, startDay), column("Due", due, dueDay), column("Scheduled", scheduled, scheduledDay), column("Repeat", recurrence, Self.small())])
		dates.distribution = .fillEqually
		dates.alignment = .top
		dates.spacing = 10
		headingRow = column("Under", heading)
		let bottom = NSStackView(views: [priority, flag, message, addButton])
		bottom.spacing = 12
		message.setContentHuggingPriority(.init(1), for: .horizontal)
		message.setContentCompressionResistancePriority(.init(1), for: .horizontal)

		let all = NSStackView(views: [stackScroll, text, column("Project", project), headingRow, dates, column("Note", noteScroll), bottom])
		all.orientation = .vertical
		all.alignment = .leading
		all.spacing = 10
		all.detachesHiddenViews = true
		all.translatesAutoresizingMaskIntoConstraints = false
		for v in all.arrangedSubviews { v.widthAnchor.constraint(equalTo: all.widthAnchor).isActive = true }
		let back = NSVisualEffectView()
		back.material = .popover
		back.state = .active
		border.boxType = .custom
		border.titlePosition = .noTitle
		border.fillColor = .clear
		border.borderWidth = 0
		border.cornerRadius = 10
		border.translatesAutoresizingMaskIntoConstraints = false
		back.addSubview(border)
		back.addSubview(all)
		NSLayoutConstraint.activate([
			all.leadingAnchor.constraint(equalTo: back.leadingAnchor, constant: 18), all.trailingAnchor.constraint(equalTo: back.trailingAnchor, constant: -18),
			all.topAnchor.constraint(equalTo: back.topAnchor, constant: 16), all.bottomAnchor.constraint(equalTo: back.bottomAnchor, constant: -14),
			border.leadingAnchor.constraint(equalTo: back.leadingAnchor), border.trailingAnchor.constraint(equalTo: back.trailingAnchor),
			border.topAnchor.constraint(equalTo: back.topAnchor), border.bottomAnchor.constraint(equalTo: back.bottomAnchor),
			back.widthAnchor.constraint(equalToConstant: 600),
		])
		window.contentView = back

		let order: [NSView] = [text, project, heading, start, due, scheduled, recurrence, note, priority, flag]
		for (a, b) in zip(order, order.dropFirst() + [text]) { a.nextKeyView = b }
	}

	// MARK: Opening and closing

	func open() {
		untouched = draft.isEmpty
		if !window.isVisible {
			fill()
			let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
			if let area = screen?.visibleFrame {
				window.layoutIfNeeded()
				window.setFrameTopLeftPoint(NSPoint(x: area.midX - window.frame.width / 2, y: area.maxY - area.height * 0.2))
			}
		}
		window.makeKeyAndOrderFront(nil)
		if window.firstResponder === window || !(window.firstResponder is NSText) { window.makeFirstResponder(text) }
		checkHealth()
	}

	/// Hides the panel. The draft stays on disk.
	private func hide() {
		suggestions.close()
		healthCheck?.cancel()
		window.orderOut(nil)
	}
	func windowShouldClose(_ sender: NSWindow) -> Bool { hide(); return false }
	func windowDidResignKey(_ notification: Notification) { suggestions.close() }

	/// Asks Purist whether it is there. Typing goes on meanwhile.
	private func checkHealth() {
		healthCheck?.cancel()
		if model.bridge.blocked == nil, !model.preferences.allowChanges {
			return showHealth("Changes are off in Settings, so tasks will wait.")
		}
		let slow = Task { [weak self] in
			try? await Task.sleep(nanoseconds: 1_000_000_000)
			if !Task.isCancelled { self?.showHealth("Obsidian is slow to answer. Tasks will be sent when it does.") }
		}
		healthCheck = Task { [weak self] in
			let problem = await AppModel.shared.problem()
			slow.cancel()
			guard !Task.isCancelled else { return }
			self?.showHealth(problem.map { $0 == Bridge.notRunning ? "Obsidian is not running. It will be started when you add." : "\($0) Tasks will wait." })
		}
	}
	private func showHealth(_ why: String?) {
		health = why
		border.borderColor = .systemOrange
		border.borderWidth = why == nil ? 0 : 2
		refreshMessage()
	}

	// MARK: The draft

	/// Puts the draft's form into the fields.
	private func fill() {
		filling = true
		defer { filling = false }
		let f = draft.form
		text.stringValue = f.text
		project.stringValue = f.destination == .inbox ? f.projectText : f.destination.name
		start.stringValue = f.start.text
		due.stringValue = f.due.text
		scheduled.stringValue = f.scheduled.text
		recurrence.stringValue = f.recurrence
		if note.string != f.note { note.string = f.note }
		window.undoManager?.removeAllActions()
		update()
		loadHeadings()
	}

	/// Everything that follows from the draft, besides the text in the fields.
	private func update() {
		let f = draft.form, today = Day.today()
		priority.selectItem(at: priorities.firstIndex(of: f.priority) ?? 0)
		flag.state = f.priority == .high ? .on : .off
		for (label, date) in [(startDay, f.start), (dueDay, f.due), (scheduledDay, f.scheduled)] {
			label.stringValue = date.day.map { Day.relative($0, today: today) == Day.short($0, today: today) ? Day.short($0, today: today, weekday: true) : "\(Day.relative($0, today: today)), \(Day.short($0, today: today, weekday: true))" } ?? (date.isReadable ? " " : "Not a date")
			label.textColor = date.isReadable ? .secondaryLabelColor : .systemRed
		}
		let isList = f.destination.isList
		for c in [start, due, scheduled, recurrence, priority, flag] as [NSControl] { c.isEnabled = !isList }
		note.isEditable = !isList
		note.isSelectable = !isList
		note.textColor = isList ? .disabledControlTextColor : .labelColor
		text.placeholderString = isList ? "Text to add" : "Task"
		headingRow.isHidden = !isList
		stackTable.reloadData()
		if let id = draft.editing, let i = draft.stack.firstIndex(where: { $0.id == id }) { stackTable.selectRowIndexes([i], byExtendingSelection: false) }
		stackScroll.isHidden = draft.stack.isEmpty
		stackHeight.constant = CGFloat(min(draft.stack.count, 6)) * 24
		let count = draft.stack.count + (draft.editing == nil && !draft.form.isEmpty ? 1 : 0)
		addButton.title = count > 1 ? "Add \(count)" : "Add"
		refreshMessage()
		resize()
	}
	private func resize() {
		guard let content = window.contentView else { return }
		content.layoutSubtreeIfNeeded()
		let height = content.fittingSize.height, old = window.frame
		if abs(old.height - height) > 0.5 { window.setFrame(NSRect(x: old.minX, y: old.maxY - height, width: 600, height: height), display: true) }
	}

	private func refreshMessage(_ problem: String? = nil) {
		if let problem { message.stringValue = problem; message.textColor = .systemRed }
		else if saveFailed { message.stringValue = "This can’t be saved on this Mac right now. Don’t close it."; message.textColor = .systemRed }
		else { message.stringValue = health ?? ""; message.textColor = .systemOrange }
		message.toolTip = message.stringValue
	}

	/// Changes the draft and saves it.
	private func change(_ edit: (inout Draft) -> Void) {
		guard !filling else { return }
		let before = draft
		edit(&draft)
		guard draft != before else { return }
		untouched = false
		save()
		update()
	}
	private func save() { do { try file.save(draft); saveFailed = false } catch { saveFailed = true } }

	func controlTextDidChange(_ n: Notification) {
		guard let f = n.object as? NSTextField else { return }
		switch f {
		case text: change { $0.form.text = f.stringValue }; suggestTags()
		case project: change { $0.form.projectText = f.stringValue; $0.form.destination = .inbox; $0.form.heading = nil }; suggestProjects()
		case start: change { $0.form.start.type(f.stringValue) }
		case due: change { $0.form.due.type(f.stringValue) }
		case scheduled: change { $0.form.scheduled.type(f.stringValue) }
		case recurrence: change { $0.form.recurrence = f.stringValue }
		default: break
		}
	}
	func textDidChange(_ notification: Notification) { change { $0.form.note = note.string } }
	func controlTextDidEndEditing(_ n: Notification) { suggestions.close() }

	@objc private func changedPriority() { change { $0.form.priority = priorities[priority.indexOfSelectedItem] } }
	@objc private func toggleFlag() {
		guard !draft.form.destination.isList else { return }
		change { $0.form.priority = $0.form.priority == .high ? .none : .high }
	}
	@objc private func changedHeading() { change { $0.form.heading = heading.indexOfSelectedItem > 0 ? headings[heading.indexOfSelectedItem - 1] : nil } }

	// MARK: Suggestions

	private func suggestProjects(all: Bool = false) {
		let typed = project.stringValue.trimmingCharacters(in: .whitespaces)
		guard all || !typed.isEmpty, let snapshot = model.store.snapshot else { return suggestions.close() }
		let lists = model.preferences.listNotes.map { (path: $0, name: (($0 as NSString).lastPathComponent as NSString).deletingPathExtension) }
		var items = PlaceSearch.matches(typed, projects: snapshot.projects, lists: lists, someday: model.preferences.offerSomeday).map { place in
			SuggestionList.Item(title: place.destination.name, label: place.label, dimmed: place.dimmed) { [weak self] in self?.choose(place.destination) }
		}
		if typed.isEmpty { items.insert(.init(title: "Inbox", label: "", dimmed: false) { [weak self] in self?.choose(.inbox) }, at: 0) }
		suggestions.show(items, under: project)
	}
	private func choose(_ d: Destination) {
		change { $0.form.destination = d; $0.form.projectText = ""; $0.form.heading = nil }
		project.stringValue = d == .inbox ? "" : d.name
		project.currentEditor()?.selectedRange = NSRange(location: (project.stringValue as NSString).length, length: 0)
		loadHeadings()
	}
	private func suggestTags() {
		guard !draft.form.destination.isList, let editor = text.currentEditor() as? NSTextView, !editor.hasMarkedText(), editor.selectedRange().length == 0,
			let known = model.store.snapshot?.knownTags, let found = TagInput.suggestions(editor.string, cursor: editor.selectedRange().location, known: known)
		else { return suggestions.close() }
		suggestions.show(found.tags.map { tag in
			.init(title: tag, label: "", dimmed: false) { editor.insertText("\(tag) ", replacementRange: found.range) }
		}, under: text)
	}

	private func loadHeadings() {
		headings = draft.form.heading.map { [$0] } ?? []
		showHeadings()
		guard case .list(let path, _) = draft.form.destination else { return }
		Task {
			struct Found: Decodable { var headings: [Heading] }
			guard case .finished(let answer) = await model.bridge.read("lists.headings", ["path": .string(path)]), let found = try? answer.decode(Found.self),
				case .list(path, _) = draft.form.destination else { return }
			headings = found.headings
			showHeadings()
		}
	}
	private func showHeadings() {
		heading.removeAllItems()
		heading.menu?.addItem(withTitle: "End of the note", action: nil, keyEquivalent: "")
		// Not addItem(withTitle:) on the button, which drops an earlier heading of the same name.
		for h in headings { heading.menu?.addItem(withTitle: String(repeating: "    ", count: max(0, h.level - 1)) + h.title, action: nil, keyEquivalent: "") }
		let i = draft.form.heading.flatMap { chosen in headings.firstIndex { $0 == chosen } ?? headings.firstIndex { $0.title == chosen.title && $0.level == chosen.level } }
		heading.selectItem(at: i.map { $0 + 1 } ?? 0)
	}

	// MARK: Keys

	private var focus: NSResponder? {
		let r = window.firstResponder
		if let editor = r as? NSTextView, editor.isFieldEditor { return editor.delegate as? NSResponder }
		return r
	}

	private func key(_ e: NSEvent) -> Bool {
		guard e.type == .keyDown else { return false }
		// While an input method is composing, every key is its own.
		if (window.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
		let mods = e.modifierFlags.intersection([.command, .option, .control, .shift]), code = Shortcut(e).code
		let isReturn = code == kVK_Return || code == kVK_ANSI_KeypadEnter
		if suggestions.isOpen, mods.isEmpty {
			switch code {
			case kVK_DownArrow: suggestions.move(1); return true
			case kVK_UpArrow: suggestions.move(-1); return true
			case kVK_Escape: suggestions.close(); return true
			case kVK_Tab:
				let inText = focus === text
				suggestions.pick()
				if !inText { window.selectKeyView(following: project) }
				return true
			default: if isReturn { suggestions.pick(); return true }
			}
		}
		if isReturn {
			switch mods {
			case [.command]: addAll(); return true
			case [.shift]: stackForm(); return true
			case []:
				if focus === note { return false }
				if focus === stackTable { editSelected(); return true }
				addAll()
				return true
			default: return false
			}
		}
		switch (code, mods) {
		case (kVK_Escape, []): escape(); return true
		case (kVK_ANSI_L, [.command, .shift]): toggleFlag(); return true
		case (kVK_ANSI_W, [.command]): hide(); return true
		case (kVK_ANSI_Z, [.command]) where untouched && draft.isEmpty: restore(); return true
		case (kVK_DownArrow, []) where focus === project: suggestProjects(all: true); return true
		case (kVK_UpArrow, []) where focus === text && !draft.stack.isEmpty:
			window.makeFirstResponder(stackTable)
			if draft.editing == nil { stackTable.selectRowIndexes([draft.stack.count - 1], byExtendingSelection: false) }
			return true
		case (kVK_DownArrow, []) where focus === stackTable && stackTable.selectedRow == draft.stack.count - 1: window.makeFirstResponder(text); return true
		case (kVK_Delete, []) where focus === stackTable: removeSelected(); return true
		default: return false
		}
	}

	private func escape() {
		if draft.isEmpty { return hide() }
		if window.firstResponder is NSText {
			// Out of the field first. The next Esc discards.
			if draft.stack.isEmpty { window.makeFirstResponder(nil) } else {
				window.makeFirstResponder(stackTable)
				if stackTable.selectedRow < 0 { stackTable.selectRowIndexes([draft.stack.count - 1], byExtendingSelection: false) }
			}
			refreshMessage("Press Esc again to discard \(draft.stack.isEmpty ? "this" : "all of these"). ⌘Z brings it back next time.")
			return
		}
		do { try file.discard(draft) } catch { saveFailed = true; return refreshMessage() }
		draft = Draft()
		untouched = true
		fill()
		hide()
	}
	/// Focuses the task with the cursor after its text, so typing adds to it.
	private func focusText() {
		window.makeFirstResponder(text)
		text.currentEditor()?.selectedRange = NSRange(location: (text.stringValue as NSString).length, length: 0)
	}
	private func restore() {
		guard let old = file.takeDiscarded() else { return NSSound.beep() }
		draft = old
		untouched = false
		fill()
		focusText()
	}

	@objc private func editSelected() {
		guard draft.stack.indices.contains(stackTable.selectedRow) else { return }
		let id = draft.stack[stackTable.selectedRow].id
		change { $0.edit(id) }
		fill()
		focusText()
	}
	private func removeSelected() {
		guard draft.stack.indices.contains(stackTable.selectedRow) else { return }
		let id = draft.stack[stackTable.selectedRow].id
		change { $0.remove(id) }
		fill()
		if draft.stack.isEmpty { window.makeFirstResponder(text) }
	}

	private func show(_ field: Entry.Field, _ why: String) {
		let views: [Entry.Field: NSView] = [.text: text, .project: project, .start: start, .due: due, .scheduled: scheduled, .recurrence: recurrence]
		window.makeFirstResponder(views[field])
		refreshMessage(why)
		NSSound.beep()
	}
	private func stackForm() {
		if let p = draft.form.problem { return show(p.field, p.message) }
		change { $0.commit() }
		fill()
		focusText()
	}

	@objc private func addAll() {
		switch draft.all() {
		case .failure(let p):
			if p.entry != draft.form.id { change { $0.show(p.entry) }; fill() }
			show(p.field, p.message)
		case .success(let entries):
			// On disk in the queue first, then out of the draft. If the app dies between, the draft drops what is queued when it opens.
			do { try model.outbox.enqueue(entries.map(OutboxItem.init(entry:))) } catch {
				return refreshMessage("These could not be saved, so nothing was added. \(error.localizedDescription)")
			}
			draft = Draft()
			save()
			fill()
			hide()
			model.attention.askPermission()
		}
	}

	// MARK: The stack

	func numberOfRows(in tableView: NSTableView) -> Int { draft.stack.count }
	func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
		// The one being edited shows what the form says.
		let e = draft.stack[row].id == draft.editing ? draft.form : draft.stack[row]
		let name = NSTextField(labelWithString: e.text), place = Self.small(), day = Self.small()
		name.lineBreakMode = .byTruncatingTail
		name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		place.stringValue = e.destination.name
		day.stringValue = e.due.day.map { Day.relative($0, today: Day.today()) } ?? ""
		let mark = NSImageView(image: Icons.symbol("flag.fill", "Flagged"))
		mark.contentTintColor = .systemOrange
		let stack = NSStackView(views: [name, NSView()] + (day.stringValue.isEmpty ? [] : [day]) + [place] + (e.priority == .high ? [mark] : []))
		stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
		return stack
	}
}

extension OutboxItem {
	/// The entry keeps its ID, so the same one can't be queued twice.
	init(entry e: Entry) {
		let r = e.request
		var lines = [e.destination.isList ? "List: \(e.destination.name)" : "Project: \(e.destination.name)"]
		if let h = e.heading { lines.append("Under: \(h.title)") }
		if !e.destination.isList {
			for (name, day) in [("Start", e.start.day), ("Due", e.due.day), ("Scheduled", e.scheduled.day)] { if let day { lines.append("\(name): \(day)") } }
			if !e.recurrence.isEmpty { lines.append("Repeat: \(e.recurrence)") }
			if e.priority != .none { lines.append("Priority: \(e.priority.title)") }
			if !e.note.isEmpty { lines.append("Note: \(e.note)") }
		}
		self.init(method: r.method, params: r.params, title: e.text, detail: lines.joined(separator: "\n"), waits: true)
		id = e.id
	}
}
