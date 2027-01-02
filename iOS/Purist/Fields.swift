import PuristCore
import SwiftUI

/// A date: shows it, and opens to a text field, quick changes and a calendar.
struct DayRow: View {
	let title: String
	let icon: Detail.Icon
	let day: String?
	var isMixed = false
	/// What is being typed. Read by `DateInput`, as in quick add on the Mac.
	@Binding var typed: String
	let change: (DayChange) -> Void
	/// Done typing. Nil where typing changes the date at once.
	var submit: (() -> Void)?
	@State private var isOpen = false
	@FocusState private var focused: Bool

	private var input: DateInput { DateInput(typed, today: Day.today()) }
	private var shown: String { isMixed ? "Multiple" : day.map { Day.relative($0, today: Day.today()) } ?? "None" }

	var body: some View {
		Button { withAnimation { isOpen.toggle() } } label: {
			HStack {
				RowLabel(title: title, symbol: icon.symbol)
				Spacer()
				Text(shown).foregroundStyle(day == nil ? .tertiary : .secondary)
				Image(systemName: "chevron.right").rotationEffect(.degrees(isOpen ? 90 : 0)).font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
			}.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.accessibilityElement(children: .ignore).accessibilityLabel("\(title), \(shown)").accessibilityAddTraits(.isButton)
		.accessibilityIdentifier("\(title) date")
		if isOpen { DayEditor(title: title, day: isMixed ? nil : day, typed: $typed, change: change, submit: submit) }
	}
}

struct DayEditor: View {
	let title: String
	let day: String?
	@Binding var typed: String
	let change: (DayChange) -> Void
	var submit: (() -> Void)?
	@FocusState private var focused: Bool
	private var input: DateInput { DateInput(typed, today: Day.today()) }

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			TextField("Type a date: tom, fri, +3, 2w, jan 5", text: $typed)
				.textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).focused($focused)
				.onSubmit { submit?() }
				.onChange(of: focused) { _, now in if !now { submit?() } }
				.accessibilityLabel("\(title), typed").accessibilityIdentifier("\(title) typed")
			switch input {
			case .day(let d): Text(Day.short(d, today: Day.today(), weekday: true)).font(.footnote).foregroundStyle(.secondary)
			case .unreadable: Text("Not a date").font(.footnote).foregroundStyle(.red)
			case .none: EmptyView()
			}
		}
		HStack {
			quick("Today", "Today", .set(Day.today()))
			quick("+1d", "Add a day", .addDay)
			quick("+1w", "Add a week", .addWeek)
			quick("+1m", "Add a month", .addMonth)
			Spacer(minLength: 0)
			if day != nil { quick("Clear", "Clear the date", .clear) }
		}
		DatePicker(title, selection: Binding { day.flatMap(Self.date) ?? Date() } set: { press(.set(Day.today($0))) }, displayedComponents: .date)
			.datePickerStyle(.graphical).labelsHidden()
	}
	private func quick(_ text: String, _ help: String, _ c: DayChange) -> some View {
		Button(text) { press(c) }.buttonStyle(.bordered).controlSize(.small).font(.footnote).lineLimit(1).accessibilityLabel("\(title): \(help)").accessibilityIdentifier("\(title) \(text)")
	}
	private func press(_ c: DayChange) {
		// Typed first, unless this replaces it.
		if c.counts, case .day = input { submit?() } else if submit != nil { typed = "" }
		focused = false
		change(c)
	}
	/// Noon that day, here.
	static func date(_ day: String) -> Date? {
		let p = day.split(separator: "-").compactMap { Int($0) }
		guard p.count == 3 else { return nil }
		return Calendar(identifier: .gregorian).date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
	}
}

/// One date of one or several tasks, from a swipe or a menu.
struct DaySheet: View {
	@Environment(AppModel.self) private var model
	@Environment(\.dismiss) private var dismiss
	let field: TaskDate
	let ids: [TaskID]
	@State private var typed = ""
	private var title: String { switch field { case .due: "Due"; case .start: "Start"; case .scheduled: "Scheduled" } }
	var body: some View {
		let _ = model.revision
		let days = Set(ids.compactMap(model.actions.task).map(field.day))
		NavigationStack {
			Form {
				Section {
					DayEditor(title: title, day: days.count == 1 ? days.first! : nil, typed: $typed) { c in
						model.actions.change(field, of: ids, c)
						if !c.counts { dismiss() }
					} submit: { send() }
				} header: { Text(ids.count == 1 ? model.actions.task(ids[0])?.text ?? "" : "\(ids.count) tasks").textCase(nil) } footer: {
					if days.count > 1 { Text("These have different dates. A day, week or month is added to each one’s own.") } else if let day = days.first ?? nil { Text("\(title) \(Day.relative(day, today: Day.today()))") }
				}
			}
			.navigationTitle("\(title) Date").navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { send(); dismiss() }.disabled(!typed.isEmpty && DateInput(typed, today: Day.today()) == .unreadable) } }
		}.presentationDetents([.large])
	}
	private func send() {
		guard let day = DateInput(typed, today: Day.today()).day else { return }
		typed = ""
		model.actions.change(field, of: ids, .set(day))
	}
}
extension TaskDate {
	func day(_ t: PuristTask) -> String? { switch self { case .due: t.due; case .start: t.start; case .scheduled: t.scheduled } }
}

/// A project to pick, with the Inbox when nothing is typed.
struct PlaceRows: View {
	@Environment(AppModel.self) private var model
	let typed: String
	var inbox = true
	var except: Set<String> = []
	var linkedFrom: PuristTask?
	let pick: (Destination) -> Void
	var body: some View {
		if inbox, typed.isEmpty || "inbox".hasPrefix(typed.lowercased()) { row("Inbox", "", false) { pick(.inbox) } }
		ForEach((model.snapshot?.places(typed, linkedFrom: linkedFrom) ?? []).filter { if case .project(let p, _) = $0.destination { return !except.contains(p) }; return true }, id: \.destination) { p in
			row(p.destination.name, p.label, p.dimmed) { pick(p.destination) }
		}
	}
	private func row(_ name: String, _ label: String, _ dimmed: Bool, _ act: @escaping () -> Void) -> some View {
		Button(action: act) { PlaceLabel(name: name, label: label, dimmed: dimmed) }.buttonStyle(.plain).accessibilityIdentifier("pickPlace")
	}
}
struct PlaceLabel: View {
	let name: String, label: String
	var dimmed = false
	var body: some View {
		HStack { Text(name); Spacer(); Text(label).font(.footnote).foregroundStyle(.secondary) }.opacity(dimmed ? 0.6 : 1).contentShape(.rect)
	}
}

struct MoveView: View {
	@Environment(AppModel.self) private var model
	@Environment(\.dismiss) private var dismiss
	@Environment(\.present) private var present
	let ids: [TaskID]
	@State private var typed = ""
	var body: some View {
		NavigationStack {
			List {
				PlaceRows(typed: typed) { d in
					if case .project(let path, _) = d { model.actions.move(ids, to: .project(path)) } else { model.actions.move(ids, to: .inbox) }
					dismiss()
				}
				if model.snapshot?.projectOptions.canCreate == true {
					Button(ids.count == 1 ? "Turn into New Project…" : "New Project…", systemImage: "folder.badge.plus") { present(ids.count == 1 ? .turnIntoProject(ids[0]) : .newProjectFor(ids)) }
				}
			}
			.searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search projects").autocorrectionDisabled()
			.navigationTitle(ids.count == 1 ? "Move to" : "Move \(ids.count) Tasks to").navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
		}
	}
}

/// Nests tasks under another one: any in the same note, or any at all once something is typed.
struct MoveUnderView: View {
	@Environment(AppModel.self) private var model
	@Environment(\.dismiss) private var dismiss
	let ids: [TaskID]
	@State private var typed = ""
	private var choices: [(id: TaskID, task: PuristTask)] {
		guard let s = model.snapshot else { return [] }
		let store = model.store, mine = Set(ids.compactMap(store.tracker.key)), notes = Set(ids.compactMap { model.actions.task($0)?.ref.path })
		func isInside(_ t: PuristTask) -> Bool { var at: String? = t.key; while let key = at { if mine.contains(key) { return true }; at = s.tasks[key]?.parent }; return false }
		let all = typed.isEmpty ? s.tasks.values.filter { notes.contains($0.ref.path) }.sorted { ($0.ref.path, $0.ref.line) < ($1.ref.path, $1.ref.line) } : s.tasks(matching: typed)
		return all.filter { !isInside($0) }.compactMap { t in store.tracker.id(t.key).flatMap { store.closed[$0] == nil ? ($0, t) : nil } }
	}
	var body: some View {
		NavigationStack {
			List {
				if typed.isEmpty, ids.contains(where: { model.actions.task($0)?.parent != nil }), let path = ids.compactMap({ model.actions.task($0)?.ref.path }).first {
					Button("Not under anything", systemImage: "arrow.turn.up.left") { model.actions.move(ids, to: path == model.snapshot?.settings.inboxFile ? .inbox : .project(path)); dismiss() }
				}
				ForEach(choices, id: \.id) { c in
					Button { model.actions.move(ids, to: .under(c.id)); dismiss() } label: {
						VStack(alignment: .leading, spacing: 2) { Text(c.task.text); if !typed.isEmpty { Text(model.snapshot?.placeName(c.task.ref.path) ?? "").font(.footnote).foregroundStyle(.secondary) } }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
					}.buttonStyle(.plain).accessibilityIdentifier("pickTask")
				}
			}
			.overlay { if choices.isEmpty { ContentUnavailableView("No other tasks here", systemImage: "circle", description: Text("Search to find one in another project.")) } }
			.searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search all open tasks").autocorrectionDisabled()
			.navigationTitle("Move Under").navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
		}
	}
}

/// A form row's label inside a button, looking as it does outside one.
struct RowLabel: View {
	let title: String, symbol: String
	var body: some View { Label { Text(title).foregroundStyle(Color.primary) } icon: { Image(systemName: symbol).foregroundStyle(.tint) } }
}
/// Icons in a column, as wide as the text size needs.
struct IconWidth: ViewModifier {
	@ScaledMetric private var width = 26.0
	func body(content: Content) -> some View { content.frame(width: width) }
}
