import PuristCore
import SwiftUI

/// Text being changed in a details screen. Saved when the field is left, and on disk until then.
@MainActor @Observable
final class FieldEdits {
	enum Field: String, Hashable { case title = "Title", due = "Due", start = "Start", scheduled = "Scheduled", recurrence = "Repeat", note = "Note" }
	/// Fields changed here and not saved yet.
	private(set) var text: [Field: String] = [:]
	@ObservationIgnored private let key: String
	@ObservationIgnored private var was: [Field: String] = [:]
	init(key: String) { self.key = key }

	func binding(_ f: Field, _ now: String, about title: String) -> Binding<String> {
		Binding { self.text[f] ?? now } set: { new in
			guard new != self.text[f] ?? now else { return }
			if self.was[f] == nil { self.was[f] = now }
			self.text[f] = new
			self.journal(title)
		}
	}
	/// What was typed and what it replaces, if it was changed. It is no longer held here.
	func take(_ f: Field) -> (new: String, old: String)? {
		defer { text[f] = nil; was[f] = nil; journal("") }
		guard let new = text[f], let old = was[f], new != old else { return nil }
		return (new, old)
	}
	private func journal(_ title: String) {
		let all = text.filter { !$0.value.isEmpty }.sorted { $0.key.rawValue < $1.key.rawValue }
		guard !all.isEmpty else { return AppModel.shared.journal.set(key, nil) }
		AppModel.shared.journal.set(key, .init(title: title.isEmpty ? "Edited text" : "\(all.map(\.key.rawValue).joined(separator: ", ")) of “\(title)”", text: all.map(\.value).joined(separator: "\n")))
	}
}

/// One task, or what several have in common.
struct TaskDetails: View {
	@Environment(AppModel.self) private var model
	@Environment(\.dismiss) private var dismiss
	@Environment(\.present) private var present
	let ids: [TaskID]
	let isSheet: Bool
	@State private var edits = FieldEdits(key: "inspector")
	@FocusState private var focus: FieldEdits.Field?

	var body: some View {
		let _ = model.revision
		let tasks = ids.compactMap(model.actions.task)
		Group {
			if tasks.isEmpty { ContentUnavailableView("This task is gone", systemImage: "circle.slash", description: Text("It was finished, moved or changed somewhere else.")) } else { form(tasks) }
		}
		.navigationTitle(ids.count == 1 ? "Task" : "\(ids.count) Tasks").navigationBarTitleDisplayMode(.inline)
		.toolbar {
			if isSheet { ToolbarItem(placement: .confirmationAction) { Button("Done") { saveAll(); dismiss() }.accessibilityIdentifier("done") } }
			ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } }
		}
		.onDisappear(perform: saveAll)
		.onChange(of: focus) { old, _ in if let old { save(old) } }
		.overlay(alignment: .bottom) { if isSheet { ToastView().padding() } }
	}

	@ViewBuilder private func form(_ tasks: [PuristTask]) -> some View {
		let one = tasks.count == 1 ? tasks[0] : nil
		let closed = ids.allSatisfy { model.store.closed[$0] != nil }, can = model.offline == nil && !closed
		Form {
			if let why = model.offline { Section { Label(why + " You can read this, and complete it.", systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.secondary) } }
			Section {
				HStack(alignment: .top, spacing: 12) {
					Button { saveAll(); model.complete(ids) } label: { Image(systemName: closed ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(closed ? .secondary : Color.priority(one?.priority ?? .none)) }
						.buttonStyle(.borderless).accessibilityLabel(closed ? "Reopen" : "Complete")
					if let one {
						TextField("Title", text: edits.binding(.title, one.text, about: one.text), axis: .vertical).font(.title3.weight(.medium)).focused($focus, equals: .title).submitLabel(.done).strikethrough(closed).disabled(!can)
							// A tall field takes Return as a new line. A title has none.
							.onChange(of: edits.text[.title]) { _, t in if let t, t.contains("\n") { edits.binding(.title, one.text, about: one.text).wrappedValue = t.replacingOccurrences(of: "\n", with: ""); focus = nil } }
							.accessibilityIdentifier("title")
					} else { Text("\(tasks.count) tasks").font(.title3.weight(.medium)) }
				}
				Button { saveAll(); present(.move(ids)) } label: {
					let paths = Set(tasks.map(\.ref.path))
					HStack { RowLabel(title: "Project", symbol: "folder"); Spacer(); Text(paths.count > 1 ? "Multiple" : model.snapshot?.placeName(paths.first!) ?? "").foregroundStyle(.secondary); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }.contentShape(.rect)
				}.buttonStyle(.plain).disabled(!can).accessibilityIdentifier("Project")
			}
			Section {
				day(.start, .start, .start, "Start", tasks, one)
				day(.due, .due, .due, "Due", tasks, one)
				day(.scheduled, .scheduled, .scheduled, "Scheduled", tasks, one)
				let rules = Set(tasks.map { $0.recurrence ?? "" })
				HStack {
					Label("Repeat", systemImage: "repeat")
					TextField(rules.count > 1 ? "Multiple" : "every week", text: edits.binding(.recurrence, rules.count == 1 ? rules.first! : "", about: one?.text ?? "")).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus, equals: .recurrence).submitLabel(.done).accessibilityIdentifier("Repeat")
				}
				let levels = Set(tasks.map(\.priority))
				Picker(selection: Binding<Priority?> { levels.count == 1 ? levels.first : nil } set: { if let p = $0 { model.actions.edit(ids, TaskChanges(priority: p)) } }) {
					if levels.count > 1 { Text("Multiple").tag(Priority?.none) }
					ForEach(Priority.allCases, id: \.self) { Text($0.title).tag(Priority?.some($0)) }
				} label: { Label("Priority", systemImage: "flag") }
			}.disabled(!can)
			if let one {
				Section("Note") {
					TextEditor(text: edits.binding(.note, one.notesText, about: one.text)).frame(minHeight: 110).focused($focus, equals: .note).disabled(!can).accessibilityLabel("Note").accessibilityIdentifier("Note")
				}
				if !one.kids.isEmpty {
					Section("Subtasks") {
						ForEach(one.kids, id: \.self) { key in
							if let kid = model.snapshot?.tasks[key], let id = model.store.tracker.id(key) {
								HStack {
									Button { model.complete([id]) } label: { Image(systemName: model.store.closed[id] == nil ? "circle" : "checkmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.borderless).accessibilityLabel("Complete")
									Button { saveAll(); if isSheet { present(.details([id])) } else { model.navigator.task = id } } label: { Text(kid.text).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain)
								}
							}
						}
					}
				}
				if let links = one.parts?.filter({ $0.kind == .link || $0.kind == .url }), !links.isEmpty {
					Section("Links") { ForEach(Array(links.enumerated()), id: \.offset) { _, part in Button(part.value, systemImage: part.kind == .url ? "safari" : "link") { model.open(part, from: one.ref.path) } } }
				}
				Section {
					if model.snapshot?.route(ofNote: one.ref.path) != nil { Button("Show in \(model.snapshot?.placeName(one.ref.path) ?? "Project")", systemImage: "arrow.right.circle") { saveAll(); model.reveal(ids[0]) } }
					Button("Move Under…", systemImage: "arrow.turn.down.right") { saveAll(); present(.under(ids)) }.disabled(!can)
					Button("Turn into Project…", systemImage: "folder.badge.plus") { saveAll(); present(.turnIntoProject(ids[0])) }.disabled(!can)
					Button("Open in Obsidian", systemImage: "arrow.up.forward.app") { model.openInObsidian(one.ref.path) }
				}
			}
			Section {
				if tasks.allSatisfy({ $0.recurrence != nil }) { Button("Skip This Time", systemImage: "forward") { saveAll(); model.actions.skip(ids) } }
				Button("Cancel Task", systemImage: "xmark.circle") { saveAll(); model.cancel(ids) }
				Button("Delete", systemImage: "trash", role: .destructive) { saveAll(); model.delete(ids); if isSheet { dismiss() } }
			}.disabled(!can)
		}
	}

	private func day(_ f: FieldEdits.Field, _ date: TaskDate, _ icon: Detail.Icon, _ title: String, _ tasks: [PuristTask], _ one: PuristTask?) -> some View {
		let days = Set(tasks.map(date.day))
		return DayRow(title: title, icon: icon, day: days.count == 1 ? days.first! : nil, isMixed: days.count > 1, typed: edits.binding(f, "", about: one?.text ?? "")) { model.actions.change(date, of: ids, $0) } submit: { save(f) }
	}

	private func saveAll() { for f in [FieldEdits.Field.title, .start, .due, .scheduled, .recurrence, .note] { save(f) } }
	private func save(_ f: FieldEdits.Field) {
		guard let t = edits.text[f] else { return }
		// A date that can't be read stays where it can be put right.
		if [.start, .due, .scheduled].contains(f) {
			guard let day = DateInput(t, today: Day.today()).day else { if t.trimmingCharacters(in: .whitespaces).isEmpty { _ = edits.take(f) }; return }
			_ = edits.take(f)
			return model.actions.change(f == .start ? .start : f == .due ? .due : .scheduled, of: ids, .set(day))
		}
		guard let (new, old) = edits.take(f) else { return }
		let text = new.trimmingCharacters(in: .whitespacesAndNewlines)
		switch f {
		case .title: if !text.isEmpty, text != old { model.actions.edit(ids, TaskChanges(text: text)) }
		case .recurrence: if text != old { model.actions.edit(ids, TaskChanges(recurrence: .some(text.isEmpty ? nil : text))) }
		case .note: model.actions.edit(ids, TaskChanges(), notes: (new, old))
		default: break
		}
	}
}

struct ProjectDetails: View {
	@Environment(AppModel.self) private var model
	@Environment(\.dismiss) private var dismiss
	private let opened: String
	let isSheet: Bool
	/// Follows the project when it is renamed here.
	private var path: String { model.navigator.current(opened) }
	init(path: String, isSheet: Bool) { opened = path; self.isSheet = isSheet }
	@State private var edits = FieldEdits(key: "project")
	@State private var choosingParent = false
	@FocusState private var focus: FieldEdits.Field?

	var body: some View {
		let can = model.offline == nil
		Group {
			if let p = model.snapshot?.project(path) { form(p).disabled(!can) } else { ContentUnavailableView("This project is gone", systemImage: "folder", description: Text("It was renamed or moved.")) }
		}
		.navigationTitle("Project").navigationBarTitleDisplayMode(.inline)
		.toolbar { if isSheet { ToolbarItem(placement: .confirmationAction) { Button("Done") { saveAll(); dismiss() }.accessibilityIdentifier("done") } } }
		.onChange(of: focus) { old, _ in if let old { save(old) } }
		.onDisappear(perform: saveAll)
		.sheet(isPresented: $choosingParent) {
			ParentPicker(except: path) { model.projects.update(path, ["parent": $0.json]) }
		}
	}
	private func form(_ p: Project) -> some View {
		Form {
			if let why = model.offline { Section { Label(why, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.secondary) } }
			Section { TextField("Name", text: edits.binding(.title, p.name, about: p.name)).font(.title3.weight(.medium)).focused($focus, equals: .title).submitLabel(.done).accessibilityIdentifier("title") }
			Section {
				let all = model.snapshot?.projectOptions.statuses ?? []
				Picker(selection: Binding { p.status } set: { model.projects.update(path, ["status": .string($0)]) }) {
					ForEach(all + (all.contains(p.status) ? [] : [p.status]), id: \.self) { Text($0.isEmpty ? "None" : $0).tag($0) }
				} label: { Label("Status", systemImage: "circle.dashed") }
				DayRow(title: "Start", icon: .start, day: p.start, typed: edits.binding(.start, "", about: p.name)) { change("start", p.start, $0) } submit: { save(.start) }
				DayRow(title: "Due", icon: .due, day: p.due, typed: edits.binding(.due, "", about: p.name)) { change("due", p.due, $0) } submit: { save(.due) }
				Toggle(isOn: Binding { p.sequential } set: { model.projects.update(path, ["sequential": .bool($0)]) }) { Label("Sequential", systemImage: "list.number") }
				let areas = model.snapshot?.projectOptions.areas ?? []
				Picker(selection: Binding { p.area } set: { model.projects.update(path, ["area": $0.json]) }) {
					Text("No area").tag(String?.none)
					ForEach(areas + (p.area.map { areas.contains($0) ? [] : [$0] } ?? []), id: \.self) { Text($0).tag(String?.some($0)) }
				} label: { Label("Area", systemImage: "square.grid.2x2") }
				Button { choosingParent = true } label: {
					HStack { RowLabel(title: "Parent", symbol: "folder"); Spacer(); Text(p.parentPath.flatMap { model.snapshot?.project($0)?.name } ?? "None").foregroundStyle(.secondary); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }.contentShape(.rect)
				}.buttonStyle(.plain).accessibilityIdentifier("Parent")
			}
			Section {
				let f = Favorite.project(path: path)
				Toggle(isOn: Binding { model.snapshot?.isFavorite(f) == true } set: { _ in model.lists.toggle(f) }) { Label("Favorite", systemImage: "star") }
				Button("Open in Obsidian", systemImage: "arrow.up.forward.app") { model.openInObsidian(path) }
			}
		}
	}
	private func change(_ key: String, _ was: String?, _ c: DayChange) {
		let now = c.apply(to: was, today: Day.today())
		if now != was { model.projects.update(path, [key: now.json]) }
	}
	private func saveAll() { for f in [FieldEdits.Field.title, .start, .due] { save(f) } }
	private func save(_ f: FieldEdits.Field) {
		guard let t = edits.text[f] else { return }
		if f == .title {
			guard let (new, old) = edits.take(f) else { return }
			let name = new.trimmingCharacters(in: .whitespacesAndNewlines)
			if !name.isEmpty, name != old { model.projects.rename(path, to: name) }
			return
		}
		guard let day = DateInput(t, today: Day.today()).day else { if t.trimmingCharacters(in: .whitespaces).isEmpty { _ = edits.take(f) }; return }
		_ = edits.take(f)
		model.projects.update(path, [f == .due ? "due" : "start": .string(day)])
	}
}

struct ParentPicker: View {
	@Environment(\.dismiss) private var dismiss
	let except: String?
	let pick: (String?) -> Void
	@State private var typed = ""
	var body: some View {
		NavigationStack {
			List {
				if typed.isEmpty { Button { pick(nil); dismiss() } label: { PlaceLabel(name: "None", label: "") }.buttonStyle(.plain) }
				PlaceRows(typed: typed, inbox: false, except: except.map { [$0] } ?? []) { if case .project(let to, _) = $0 { pick(to); dismiss() } }
			}
			.searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search projects").autocorrectionDisabled()
			.navigationTitle("Parent Project").navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
		}
	}
}

/// Asks what a new project should be.
struct ProjectForm: View {
	enum Kind: Hashable { case new(area: String?, parent: String?), turn(TaskID), move([TaskID]), answer(name: String, button: String) }
	struct Answer { var name: String, status: String, area: String?, parent: String?, sequential: Bool }
	@Environment(AppModel.self) private var model
	@Environment(Preferences.self) private var preferences
	@Environment(\.dismiss) private var dismiss
	let kind: Kind
	/// For Process Inbox, which does the rest itself.
	var then: ((Answer) -> Void)?
	@State private var name = ""
	@State private var status = ""
	@State private var area: String?
	@State private var parent: String?
	@State private var sequential = true
	@State private var choosingParent = false
	@FocusState private var focused: Bool
	init(_ kind: Kind, then: ((Answer) -> Void)? = nil) { self.kind = kind; self.then = then }

	private var button: String {
		switch kind { case .new, .move: "New Project"; case .turn: "Turn into Project"; case .answer(_, let b): b }
	}
	private var why: String? { model.offline ?? model.snapshot?.projectOptions.problem }
	var body: some View {
		NavigationStack {
			Form {
				if let why { Section { Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } header: { Text("Projects can’t be created now") } }
				Section { TextField("Name", text: $name).focused($focused).submitLabel(.done).accessibilityIdentifier("projectName")
					.onChange(of: name) { model.journal.set("project", name.isEmpty ? nil : .init(title: "Project name", text: name)) } }
				Section {
					Picker("Status", selection: $status) { ForEach(model.snapshot?.projectOptions.statuses ?? [], id: \.self) { Text($0).tag($0) } }
					Picker("Area", selection: $area) { Text("No area").tag(String?.none); ForEach(model.snapshot?.projectOptions.areas ?? [], id: \.self) { Text($0).tag(String?.some($0)) } }
					Button { choosingParent = true } label: { PlaceLabel(name: "Parent", label: parent.flatMap { model.snapshot?.project($0)?.name } ?? "None") }.buttonStyle(.plain)
					Toggle("Sequential", isOn: $sequential)
				}
			}
			.navigationTitle(button).navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.journal.set("project", nil); dismiss() } }
				ToolbarItem(placement: .confirmationAction) { Button("Create") { done() }.disabled(why != nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("createProject") }
			}
			.sheet(isPresented: $choosingParent) { ParentPicker(except: nil) { parent = $0 } }
		}
		.onAppear {
			guard status.isEmpty else { return }
			status = preferences.newProjectStatus ?? model.snapshot?.settings.activeStatus ?? ""
			sequential = preferences.newProjectSequential
			switch kind {
			case .new(let a, let p): area = a; parent = p; focused = true
			case .turn(let id): name = model.actions.task(id)?.text ?? ""
			case .move: focused = true
			case .answer(let n, _): name = n; if n.isEmpty { focused = true }
			}
		}
	}
	private func done() {
		let a = Answer(name: name.trimmingCharacters(in: .whitespacesAndNewlines), status: status, area: area, parent: parent, sequential: sequential)
		dismiss()
		// The queue has the name from here on, and keeps it if the project can't be made.
		model.journal.set("project", nil)
		if let then { return then(a) }
		let navigator = model.navigator
		switch kind {
		case .turn(let id): model.projects.turnIntoProject(id, name: a.name, status: a.status, area: a.area, parent: a.parent, sequential: a.sequential) { if let path = $0 { navigator.go(.project(path)) } }
		case .move(let ids):
			navigator.closeSheets()
			model.projects.create(a.name, area: a.area, parent: a.parent, status: a.status, sequential: a.sequential) { [model] in if let path = $0 { model.actions.move(ids, to: .project(path)) } }
		default: model.projects.create(a.name, area: a.area, parent: a.parent, status: a.status, sequential: a.sequential) { if let path = $0 { navigator.go(.project(path)) } }
		}
	}
}
