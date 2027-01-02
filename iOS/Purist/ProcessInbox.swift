import PuristCore
import SwiftUI

/// One Inbox task at a time. The next one shows at once, while the change is being made.
@MainActor @Observable
final class ProcessModel {
	/// What has been typed for a task and not saved yet, by field.
	struct Typed { var text: [String: String] = [:]; var priority: Priority? }
	private(set) var typed: [TaskID: Typed] = [:]
	private(set) var queue: [TaskID] = []
	@ObservationIgnored private var skipped: Set<TaskID> = []
	@ObservationIgnored private var handled: Set<TaskID> = []
	@ObservationIgnored private var observer: UUID?
	var unreadable = false
	private var model: AppModel { .shared }
	private var actions: Actions { model.actions }
	var current: TaskID? { queue.first }

	func open() {
		guard observer == nil else { return }
		observer = model.store.observe { [weak self] _ in self?.refresh() }
		refresh()
	}
	func close() {
		if let observer { model.store.stopObserving(observer) }
		observer = nil
		// Typed for a task and left without moving it: kept, as an edit of the task.
		for id in typed.keys where !handled.contains(id) { if let c = changes(id), !c.isEmpty, actions.offline == nil { forget(id); actions.edit([id], c) } }
	}
	private func refresh() { queue = ProcessQueue.tasks(model.store, skipped: skipped, handled: handled) }

	func binding(_ key: String, _ id: TaskID, _ now: String) -> Binding<String> {
		Binding { self.typed[id]?.text[key] ?? now } set: { new in
			guard new != self.typed[id]?.text[key] ?? now else { return }
			self.typed[id, default: Typed()].text[key] = new
			self.unreadable = false
			self.journal()
		}
	}
	func day(_ key: String, _ id: TaskID, _ now: String?) -> String? {
		guard let t = typed[id]?.text[key] else { return now }
		return DateInput(t, today: Day.today()).day
	}
	func priority(_ id: TaskID, _ now: Priority) -> Binding<Priority> { Binding { self.typed[id]?.priority ?? now } set: { self.typed[id, default: Typed()].priority = $0 } }
	/// Titles and dates typed here are on disk until they are saved or the task is dealt with another way.
	private func journal() {
		let all = typed.sorted { $0.key < $1.key }.compactMap { id, t -> String? in
			guard !t.text.isEmpty else { return nil }
			return (t.text["Title"] == nil ? "Title: \(actions.task(id)?.text ?? "")" : "") + t.text.sorted { $0.key < $1.key }.map { "\n\($0.key): \($0.value)" }.joined()
		}
		model.journal.set("process", all.isEmpty ? nil : .init(title: "Typed in Process Inbox", text: all.joined(separator: "\n").trimmingCharacters(in: .newlines)))
	}
	private func forget(_ id: TaskID) { typed[id] = nil; journal() }

	/// What was changed, or nil if a date can't be read.
	private func changes(_ id: TaskID) -> TaskChanges? {
		var c = TaskChanges()
		guard let task = actions.task(id), let t = typed[id] else { return c }
		if let s = t.text["Title"]?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s != task.text { c.text = s }
		if let s = t.text["Repeat"]?.trimmingCharacters(in: .whitespacesAndNewlines), s != task.recurrence ?? "" { c.recurrence = .some(s.isEmpty ? nil : s) }
		if let p = t.priority, p != task.priority { c.priority = p }
		for (key, was) in [("Start", task.start), ("Due", task.due), ("Scheduled", task.scheduled)] {
			guard let s = t.text[key] else { continue }
			let day: String?
			switch DateInput(s, today: Day.today()) {
			case .day(let d): day = d
			case .none: day = nil
			case .unreadable: unreadable = true; return nil
			}
			guard day != was else { continue }
			if key == "Start" { c.start = .some(day) } else if key == "Due" { c.due = .some(day) } else { c.scheduled = .some(day) }
		}
		return c
	}

	// MARK: Doing

	/// On to the next one. This one comes back, with what was typed, if it can't be done.
	private func start(_ id: TaskID) { handled.insert(id); refresh() }
	private func finish(_ id: TaskID, _ ok: Bool) { handled.remove(id); if ok { forget(id) }; if observer != nil { refresh() } }

	func move(_ id: TaskID, to d: Destination) {
		guard let c = changes(id) else { return }
		start(id)
		let spot: Spot = if case .project(let path, _) = d { .project(path) } else { .inbox }
		actions.file(id, c, to: spot) { [self] in finish(id, $0) }
	}
	func skip(_ id: TaskID) {
		if let c = changes(id), !c.isEmpty, actions.offline == nil { actions.edit([id], c) }
		skipped.insert(id); forget(id); refresh()
	}
	func complete(_ id: TaskID) { Alerts.ask(actions.questionBeforeClosing([id], "Complete")) { [self] in forget(id); actions.complete([id]) } }
	func cancel(_ id: TaskID) { Alerts.ask(actions.questionBeforeClosing([id], "Cancel")) { [self] in if actions.offline == nil { forget(id) }; actions.cancel([id]) } }
	func delete(_ id: TaskID) {
		Alerts.ask(actions.questionBeforeDeleting([id])) { [self] in
			start(id)
			actions.delete([id]) { [self] in finish(id, true) }
		}
	}
	func name(_ id: TaskID) -> String {
		let t = typed[id]?.text["Title"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		return t.isEmpty ? actions.task(id)?.text ?? "" : t
	}
	func turnIntoProject(_ id: TaskID, _ f: ProjectForm.Answer) {
		guard var c = changes(id) else { return }
		// The title becomes the project's name instead.
		c.text = nil
		start(id)
		actions.file(id, c, to: nil) { [self] ok in
			guard ok else { return finish(id, false) }
			model.projects.turnIntoProject(id, name: f.name, status: f.status, area: f.area, parent: f.parent, sequential: f.sequential) { [self] in finish(id, $0 != nil) }
		}
	}
	func addToNewProject(_ id: TaskID, _ f: ProjectForm.Answer) {
		guard let c = changes(id) else { return }
		start(id)
		model.projects.create(f.name, area: f.area, parent: f.parent, status: f.status, sequential: f.sequential) { [self] path in
			guard let path else { return finish(id, false) }
			actions.file(id, c, to: .project(path)) { [self] in finish(id, $0) }
		}
	}
}

struct ProcessInboxView: View {
	@Environment(AppModel.self) private var model
	@Environment(\.dismiss) private var dismiss
	@State private var process = ProcessModel()
	@State private var typed = ""
	@State private var editing = false
	@State private var asking: Asking?
	private enum Asking: Identifiable { case turn(TaskID), add(TaskID); var id: String { "\(self)" } }

	var body: some View {
		let _ = model.revision
		NavigationStack {
			Group {
				if let id = process.current, let task = model.actions.task(id) { form(id, task).id(id) } else {
					ContentUnavailableView("Nothing left to process", systemImage: "tray").accessibilityIdentifier("processDone")
				}
			}
			.navigationTitle(process.queue.isEmpty ? "Process Inbox" : "\(process.queue.count) to Process").navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("closeProcess") }
				ToolbarItem(placement: .primaryAction) { Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }.disabled(!model.canUndo).accessibilityIdentifier("processUndo") }
				ToolbarItemGroup(placement: .bottomBar) { if let id = process.current { bar(id) } }
			}
			.sheet(item: $asking) { a in
				switch a {
				case .turn(let id): ProjectForm(.answer(name: process.name(id), button: "Turn into Project")) { process.turnIntoProject(id, $0) }
				case .add(let id): ProjectForm(.answer(name: "", button: "Add to New Project")) { process.addToNewProject(id, $0) }
				}
			}
		}
		.interactiveDismissDisabled(!process.typed.isEmpty)
		.onAppear { process.open() }
		.onDisappear { process.close() }
		.onChange(of: process.current) { typed = ""; editing = false }
	}

	@ViewBuilder private func bar(_ id: TaskID) -> some View {
		let can = model.offline == nil
		Button("Complete", systemImage: "checkmark.circle") { process.complete(id) }.accessibilityIdentifier("processComplete")
		Spacer()
		Button("Skip", systemImage: "forward") { process.skip(id) }.accessibilityIdentifier("processSkip")
		Spacer()
		Button("Delete", systemImage: "trash") { process.delete(id) }.disabled(!can).accessibilityIdentifier("processDelete")
		Spacer()
		Menu("More", systemImage: "ellipsis.circle") {
			Button("Edit Details", systemImage: "slider.horizontal.3") { withAnimation { editing = true } }
			Button("Turn into Project…", systemImage: "folder.badge.plus") { asking = .turn(id) }.disabled(!can)
			Button("Add to New Project…", systemImage: "plus.rectangle.on.folder") { asking = .add(id) }.disabled(!can)
			Button("Cancel Task", systemImage: "xmark.circle") { process.cancel(id) }.disabled(!can)
		}.accessibilityIdentifier("processMore")
	}

	private func form(_ id: TaskID, _ t: PuristTask) -> some View {
		List {
			if let why = model.offline { Section { Label("\(why) You can only complete tasks now.", systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.secondary) } }
			Section {
				TextField("Task title", text: process.binding("Title", id, t.text), axis: .vertical).font(.title3.weight(.medium)).accessibilityIdentifier("processTitle")
				DisclosureGroup(isExpanded: $editing) {
					Picker(selection: process.priority(id, t.priority)) { ForEach(Priority.allCases, id: \.self) { Text($0 == .none ? "No priority" : $0.title).tag($0) } } label: { Label("Priority", systemImage: "flag") }
					day("Start", .start, id, t.start)
					day("Due", .due, id, t.due)
					day("Scheduled", .scheduled, id, t.scheduled)
					HStack { Label("Repeat", systemImage: "repeat"); TextField("every week", text: process.binding("Repeat", id, t.recurrence ?? "")).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled() }
				} label: { Text(summary(id, t)).foregroundStyle(.secondary).font(.subheadline) }
				if process.unreadable { Text("One of the dates can’t be read.").foregroundStyle(.red) }
			} header: { Text("From \(model.snapshot?.placeName(t.ref.path) ?? "Inbox")").textCase(nil) }
			if !t.children.isEmpty {
				Section { ForEach(t.children, id: \.line) { c in child(c, t) } } header: { Text(t.under).textCase(nil) } footer: { Text("These move or are deleted along with the task.") }
			}
			Section("Move to") {
				TextField("Search projects", text: $typed).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("processSearch")
				PlaceRows(typed: typed.trimmingCharacters(in: .whitespaces), inbox: false, linkedFrom: t) { process.move(id, to: $0) }.disabled(model.offline != nil)
				if model.snapshot?.projectOptions.canCreate == true { Button("Turn into New Project…", systemImage: "folder.badge.plus") { asking = .turn(id) }.disabled(model.offline != nil) }
			}
		}.listStyle(.insetGrouped)
	}
	private func day(_ key: String, _ icon: Detail.Icon, _ id: TaskID, _ now: String?) -> some View {
		DayRow(title: key, icon: icon, day: process.day(key, id, now), typed: process.binding(key, id, now ?? "")) { c in
			process.binding(key, id, now ?? "").wrappedValue = c.apply(to: process.day(key, id, now), today: Day.today()) ?? ""
		}
	}
	private func summary(_ id: TaskID, _ t: PuristTask) -> String {
		let days = [("Start", t.start), ("Due", t.due), ("Scheduled", t.scheduled)].compactMap { key, now in process.day(key, id, now).map { "\(key) \(Day.relative($0, today: Day.today()))" } }
		return days.isEmpty ? "Edit Details" : days.joined(separator: " · ")
	}
	private func child(_ c: TaskChild, _ t: PuristTask) -> some View {
		let sub = c.task.flatMap { model.snapshot?.tasks[$0] }
		return HStack(alignment: .firstTextBaseline) {
			Image(systemName: c.kind == "task" ? "circle" : "circle.fill").font(.system(size: c.kind == "task" ? 13 : 5)).foregroundStyle(.secondary).frame(width: 14)
			TaskText(text: sub?.text ?? c.text ?? "", parts: sub.map(\.parts) ?? t.notes.first { $0.line == c.line }?.parts, note: t.ref.path)
		}.font(.subheadline).padding(.leading, CGFloat(c.depth) * 16)
	}
}
