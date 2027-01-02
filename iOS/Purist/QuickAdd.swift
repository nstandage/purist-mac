import AppIntents
import PuristCore
import SwiftUI

/// The draft in quick add. It is on disk from the first letter until it is queued or discarded.
@MainActor @Observable
final class QuickAddModel {
	private(set) var draft: Draft
	private(set) var saveFailed = false
	private(set) var problem: Draft.Problem?
	private(set) var headings: [Heading] = []
	/// Where a new one starts, from the list quick add was opened in.
	private let start: Destination
	private var model: AppModel { .shared }

	init(into route: Route?) {
		let model = AppModel.shared
		var d = model.drafts.load()
		// Already on their way, if the app was stopped between queueing them and clearing the draft.
		d.drop(Set(model.outbox.items.map(\.id)))
		if case .project(let path)? = route, let p = model.snapshot?.project(path), p.kind != .other { start = .project(path: path, name: p.name) } else { start = .inbox }
		if d.isEmpty { d.form.destination = start }
		draft = d
		loadHeadings()
	}
	/// Nothing has been typed: only the list it started from is filled in.
	var isUntouched: Bool {
		var d = draft
		if d.form.destination == start { d.form.destination = .inbox }
		return d.isEmpty
	}
	var count: Int { draft.others + (draft.editing == nil && !isFormEmpty ? 1 : 0) }
	private var isFormEmpty: Bool { var f = draft.form; if f.destination == start { f.destination = .inbox }; return f.isEmpty }

	func change(_ edit: (inout Draft) -> Void) {
		// A copy, because `edit` may look at the draft too.
		var new = draft
		edit(&new)
		guard new != draft else { return }
		draft = new
		problem = nil
		save()
	}
	func binding<T>(_ path: WritableKeyPath<Entry, T>) -> Binding<T> { Binding { self.draft.form[keyPath: path] } set: { v in self.change { $0.form[keyPath: path] = v } } }
	private func save() {
		do { try model.drafts.save(isUntouched ? Draft() : draft); saveFailed = false } catch { saveFailed = true }
	}
	func choose(_ d: Destination) { change { $0.form.destination = d; $0.form.projectText = ""; $0.form.heading = nil }; loadHeadings() }

	/// Puts this one on the stack and starts another.
	func another() -> Bool {
		if let p = draft.form.problem { problem = .init(entry: draft.form.id, field: p.field, message: p.message); return false }
		change { $0.commit(); if $0.form.isEmpty { $0.form.destination = start } }
		loadHeadings()
		return true
	}
	func edit(_ id: UUID) { change { if isFormEmpty { $0.form.destination = .inbox }; $0.edit(id) }; loadHeadings() }
	func remove(_ id: UUID) { change { $0.remove(id) } }

	/// Queues everything. True once it is safe in the queue.
	func add() -> Bool {
		var all = draft
		if isFormEmpty, !all.stack.isEmpty { all.form.destination = .inbox }
		switch all.all() {
		case .failure(let p):
			if p.entry != draft.form.id { change { $0.show(p.entry) } }
			problem = p
			return false
		case .success(let entries):
			do { try model.outbox.enqueue(entries.map(OutboxItem.init(entry:))) } catch { saveFailed = true; return false }
			draft = Draft()
			save()
			let n = entries.count
			if let why = model.offline { model.show(.init(text: "\(n == 1 ? "Saved" : "\(n) saved"). \(why) \(n == 1 ? "It" : "They") will be sent when possible.")) }
			return true
		}
	}
	func discard() -> Bool { do { try model.drafts.discard(draft); draft = Draft(); return true } catch { saveFailed = true; return false } }
	var canRestore: Bool { isUntouched && model.drafts.hasDiscarded }
	func restore() { if let old = model.drafts.takeDiscarded() { draft = old; loadHeadings() } }

	private func loadHeadings() {
		headings = draft.form.heading.map { [$0] } ?? []
		guard case .list(let path, _) = draft.form.destination else { return }
		Task {
			struct Found: Decodable { var headings: [Heading] }
			guard case .finished(let answer) = await model.client.read("lists.headings", ["path": .string(path)]), let found = try? answer.decode(Found.self), case .list(path, _) = draft.form.destination else { return }
			headings = found.headings
			// The same heading, if its line has moved.
			if let was = draft.form.heading, !headings.contains(was), let now = headings.first(where: { $0.title == was.title && $0.level == was.level }) { change { $0.form.heading = now } }
		}
	}
}

struct QuickAddView: View {
	@Environment(AppModel.self) private var model
	@Environment(Preferences.self) private var preferences
	@Environment(\.dismiss) private var dismiss
	@State private var quick: QuickAddModel?
	let into: Route?
	var body: some View {
		NavigationStack { if let quick { QuickAddForm(quick: quick, close: { dismiss() }) } else { Color.clear } }
			.onAppear { if quick == nil { quick = QuickAddModel(into: into) } }
	}
}

private struct QuickAddForm: View {
	@Environment(AppModel.self) private var model
	@Environment(Preferences.self) private var preferences
	@Bindable var quick: QuickAddModel
	let close: () -> Void
	@State private var choosing = false
	@State private var asking = false
	/// Whichever field it is for: the date fields keep their own focus.
	@State private var hasKeyboard = false
	/// Where typing got to. Not SwiftUI's text selection: that stops the app when the text is replaced under it (iOS 18.5).
	@State private var cursor: Int?
	@FocusState private var focused: Entry.Field?

	private var form: Entry { quick.draft.form }
	private var isList: Bool { form.destination.isList }

	var body: some View {
		ScrollViewReader { scroll in
		Form {
			if quick.saveFailed { Section { Label("This can’t be saved on this device right now. Don’t close it.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) } }
			if let p = quick.problem { Section { Label(p.message, systemImage: "exclamationmark.circle").foregroundStyle(.red).accessibilityIdentifier("problem") }.id("problem") }
			if !quick.draft.stack.isEmpty {
				Section("Adding") {
					ForEach(quick.draft.stack) { e in
						let shown = e.id == quick.draft.editing ? form : e
						Button { quick.edit(e.id); focused = .text } label: {
							HStack {
								if e.id == quick.draft.editing { Image(systemName: "pencil").foregroundStyle(.tint) }
								Text(shown.text).lineLimit(1)
								Spacer()
								Text([shown.due.day.map { Day.relative($0, today: Day.today()) }, shown.destination.name].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
								if shown.priority == .high { Image(systemName: "flag.fill").foregroundStyle(.orange).accessibilityLabel("Flagged") }
							}.contentShape(.rect)
						}.buttonStyle(.plain).accessibilityIdentifier("stacked")
					}.onDelete { for i in $0.map({ quick.draft.stack[$0].id }) { quick.remove(i) } }
				}
			}
			Section {
				TextField(isList ? "Text to add" : "Task", text: quick.binding(\.text), axis: .vertical).font(.title3).focused($focused, equals: .text).submitLabel(.done).accessibilityIdentifier("quickText")
					
					.onChange(of: form.text) { old, t in
						// What is the same at the end of both is after the cursor.
						cursor = t.utf16.count - min(zip(old.utf16.reversed(), t.utf16.reversed()).prefix { $0 == $1 }.count, old.utf16.count, t.utf16.count)
						if t.contains("\n") { quick.change { $0.form.text = t.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces) }; add() }
					}
				if let found = tags {
					ScrollView(.horizontal, showsIndicators: false) {
						HStack { ForEach(found.tags.prefix(20), id: \.self) { tag in Button(tag) { complete(tag, found.range) }.buttonStyle(.bordered).controlSize(.small).accessibilityIdentifier("tag") } }
					}
				}
			}
			Section {
				Button { choosing = true } label: {
					HStack { RowLabel(title: "Project", symbol: "folder"); Spacer(); Text(form.destination.name).foregroundStyle(.secondary); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }.contentShape(.rect)
				}.buttonStyle(.plain).accessibilityIdentifier("quickProject")
				if isList {
					Picker(selection: quick.binding(\.heading)) {
						Text("End of the note").tag(Heading?.none)
						ForEach(quick.headings, id: \.line) { h in Text(String(repeating: "  ", count: max(0, h.level - 1)) + h.title).tag(Heading?.some(h)) }
					} label: { Label("Under", systemImage: "text.alignleft") }
				}
			}
			if !isList {
				Section {
					day("Start", .start, \.start)
					day("Due", .due, \.due)
					day("Scheduled", .scheduled, \.scheduled)
					HStack { Label("Repeat", systemImage: "repeat"); TextField("every week", text: quick.binding(\.recurrence)).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled().focused($focused, equals: .recurrence).accessibilityIdentifier("quickRepeat") }
				}
				Section("Note") { TextEditor(text: quick.binding(\.note)).frame(minHeight: 70).focused($focused, equals: .note).accessibilityLabel("Note").accessibilityIdentifier("quickNote") }
				Section {
					Picker(selection: quick.binding(\.priority)) { ForEach(Priority.allCases, id: \.self) { Text($0 == .none ? "No priority" : $0.title).tag($0) } } label: { Label("Priority", systemImage: "exclamationmark") }
					Toggle(isOn: Binding { form.priority == .high } set: { on in quick.change { $0.form.priority = on ? .high : .none } }) { Label("Flag", systemImage: "flag") }.accessibilityIdentifier("quickFlag")
				}
			}
			if quick.canRestore { Section { Button("Bring Back What Was Discarded", systemImage: "arrow.uturn.backward") { quick.restore() } } }
			if let why = model.offline { Section { Label("\(why) What you add waits on this device.", systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.secondary) } }
		}
		// Add is always in reach, so what stops it may be out of view.
		.onChange(of: quick.problem) { _, p in if let p { withAnimation { scroll.scrollTo("problem", anchor: .top) }; UIAccessibility.post(notification: .announcement, argument: p.message) } }
		}
		.navigationTitle("New Task").navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .cancellationAction) { Button("Close") { if quick.isUntouched { close() } else { asking = true } }.accessibilityIdentifier("closeQuickAdd") }
			ToolbarItem(placement: .confirmationAction) { Button(quick.count > 1 ? "Add \(quick.count)" : "Add") { add() }.fontWeight(.semibold).accessibilityIdentifier("addTasks") }
		}
		.onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in hasKeyboard = true }
		.onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in hasKeyboard = false }
		// Above the keyboard, which covers a bottom toolbar.
		.safeAreaInset(edge: .bottom, spacing: 0) {
			HStack {
				Button("Add Another", systemImage: "plus.rectangle.on.rectangle") { if quick.another() { focused = .text } else { showProblem() } }.accessibilityIdentifier("another")
				Spacer()
				if hasKeyboard { Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }.labelStyle(.iconOnly).accessibilityIdentifier("hideKeyboard") }
			}.padding(.horizontal).padding(.vertical, 10).background(.bar)
		}
		.confirmationDialog("Keep this for later?", isPresented: $asking, titleVisibility: .visible) {
			Button("Keep Draft") { close() }
			Button("Discard", role: .destructive) { if quick.discard() { close() } }
		} message: { Text("A draft is here the next time you add a task.") }
		.sheet(isPresented: $choosing) { DestinationPicker { quick.choose($0) } }
		.onAppear { if quick.draft.stack.isEmpty || !form.text.isEmpty { focused = .text } }
	}

	private func day(_ title: String, _ icon: Detail.Icon, _ path: WritableKeyPath<Entry, DateField>) -> some View {
		DayRow(title: title, icon: icon, day: form[keyPath: path].day, typed: Binding { form[keyPath: path].text } set: { t in quick.change { $0.form[keyPath: path].type(t) } }) { c in
			quick.change { $0.form[keyPath: path] = DateField(day: c.apply(to: $0.form[keyPath: path].day, today: Day.today())) }
		}
	}
	private func add() { if quick.add() { close() } else { showProblem() } }
	private func showProblem() { if let f = quick.problem?.field, [.text, .recurrence].contains(f) { focused = f } }

	// MARK: Tags

	private var tags: (range: NSRange, tags: [String])? {
		guard !isList, focused == .text, let known = model.snapshot?.knownTags else { return nil }
		return TagInput.suggestions(form.text, cursor: min(cursor ?? (form.text as NSString).length, (form.text as NSString).length), known: known)
	}
	private func complete(_ tag: String, _ range: NSRange) {
		let text = (form.text as NSString).replacingCharacters(in: range, with: "\(tag) ")
		quick.change { $0.form.text = text }
	}
}

/// Where a new task goes: a project, the Inbox or a list note.
private struct DestinationPicker: View {
	@Environment(AppModel.self) private var model
	@Environment(Preferences.self) private var preferences
	@Environment(\.dismiss) private var dismiss
	let pick: (Destination) -> Void
	@State private var typed = ""
	var body: some View {
		let lists = preferences.listNotes.map { (path: $0, name: (($0 as NSString).lastPathComponent as NSString).deletingPathExtension) }
		let places = PlaceSearch.matches(typed, projects: model.snapshot?.projects ?? [], lists: lists, someday: preferences.offerSomeday)
		NavigationStack {
			List {
				if typed.isEmpty || "inbox".hasPrefix(typed.lowercased()) { Button { pick(.inbox); dismiss() } label: { PlaceLabel(name: "Inbox", label: "") }.buttonStyle(.plain).accessibilityIdentifier("pickPlace") }
				ForEach(places, id: \.destination) { p in Button { pick(p.destination); dismiss() } label: { PlaceLabel(name: p.destination.name, label: p.label, dimmed: p.dimmed) }.buttonStyle(.plain).accessibilityIdentifier("pickPlace") }
			}
			.searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search projects").autocorrectionDisabled()
			.navigationTitle("Project").navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
		}
	}
}

/// For the Action button, Shortcuts and Siri.
struct NewTaskIntent: AppIntent {
	static let title: LocalizedStringResource = "New Purist Task"
	static let description = IntentDescription("Opens Purist ready to type a task.")
	static let openAppWhenRun = true
	@MainActor func perform() async throws -> some IntentResult {
		AppModel.shared.navigator.requested = .quickAdd
		return .result()
	}
}
struct PuristShortcuts: AppShortcutsProvider {
	static var appShortcuts: [AppShortcut] {
		AppShortcut(intent: NewTaskIntent(), phrases: ["New \(.applicationName) task", "Add a task to \(.applicationName)"], shortTitle: "New Task", systemImageName: "plus.circle")
	}
}
