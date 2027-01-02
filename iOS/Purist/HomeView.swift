import PuristCore
import SwiftUI

/// The whole sidebar: everywhere there is to go, search, and what needs attention.
struct HomeView: View {
	@Environment(AppModel.self) private var model
	@Environment(Preferences.self) private var preferences
	@Environment(Navigator.self) private var navigator
	@Environment(\.present) private var present
	@State private var typed = ""
	@State private var searching = false
	@State private var editing = EditMode.inactive
	private var can: Bool { model.offline == nil }

	var body: some View {
		@Bindable var navigator = navigator
		List(selection: navigator.isWide ? $navigator.route : nil) {
			if typed.trimmingCharacters(in: .whitespaces).isEmpty { places } else { SearchResults(typed: typed) }
		}
		.listStyle(.sidebar)
		.environment(\.editMode, $editing)
		.onChange(of: can) { if !can { editing = .inactive } }
		.navigationTitle("Purist")
		.searchable(text: $typed, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search tasks or go to a list")
		.autocorrectionDisabled()
		.refreshable { await model.refresh() }
		.contentMargins(.bottom, navigator.isWide ? 20 : 90, for: .scrollContent)
		.safeAreaInset(edge: .top, spacing: 0) { NoticeBar() }
		.overlay(alignment: .bottom) { if !navigator.isWide, !searching, !editing.isEditing { FloatingBar() } }
		.toolbar {
			// Not beside the headings: iOS makes each heading one thing, and VoiceOver could not get to a button in it.
			ToolbarItem(placement: .primaryAction) {
				if editing.isEditing { Button("Done") { withAnimation { editing = .inactive } }.fontWeight(.semibold).accessibilityIdentifier("doneReordering") } else {
					Menu("New and Order", systemImage: "ellipsis.circle") {
						Button("New Project…", systemImage: "folder.badge.plus") { present(.newProject(area: nil, parent: nil)) }
						Button("New Perspective…", systemImage: "square.3.layers.3d") { present(.perspective(nil)) }
						// A long press opens a row's menu, so dragging needs handles.
						Button("Reorder Favorites and Projects", systemImage: "arrow.up.arrow.down") { withAnimation { editing = .active } }
					}.disabled(!can || model.snapshot == nil).accessibilityIdentifier("new")
				}
			}
			ToolbarItem(placement: .primaryAction) { Button("Settings", systemImage: "gearshape") { present(.settings) }.accessibilityIdentifier("settings") }
		}
		.onChange(of: navigator.closing) { searching = false; typed = "" }
	}

	@ViewBuilder private var places: some View {
		if let s = model.snapshot {
			let all = s.sidebar
			Section { ForEach(all.filter { $0.route != nil }) { place($0, depth: 0) } }
			ForEach(all.filter { $0.route == nil }) { heading in
				let folded = preferences.isFolded(heading.id)
				Section(isExpanded: Binding { !folded.wrappedValue } set: { folded.wrappedValue = !$0 }) { section(heading) } header: {
					Text(heading.title)
				}
			}
		} else {
			Section { Text(model.isSetUp ? model.store.reach.problem ?? "Reading your tasks…" : HTTPClient.noServer).foregroundStyle(.secondary) }
		}
		Section {
			Button { present(.attention) } label: {
				HStack {
					Label("Needs Attention", systemImage: model.attention.isEmpty ? "checkmark.seal" : "exclamationmark.triangle")
					Spacer()
					if !model.attention.isEmpty { Pill(count: model.attention.count, color: .red, label: "needing attention") }
					if !model.waiting.isEmpty { Text("\(model.waiting.count) waiting").font(.footnote).foregroundStyle(.secondary) }
				}.contentShape(.rect)
			}.buttonStyle(.plain).accessibilityIdentifier("needsAttention")
			Button { present(.settings) } label: { Label("Settings", systemImage: "gearshape").frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain)
		}
	}

	@ViewBuilder private func section(_ heading: SidebarItem) -> some View {
		switch heading.id {
		case .heading("favorites"):
			ForEach(heading.children) { place($0, depth: 0) }
				.onMove(perform: can && editing.isEditing ? { from, to in if let i = from.first, let r = heading.children[i].route, let f = Favorite(r) { model.lists.place(f, at: to) } } : nil)
		case .heading("projects"):
			let rows = flat(heading.children, 0)
			ForEach(rows, id: \.item.id) { row in place(row.item, depth: row.depth).moveDisabled(row.item.project == nil) }
				.onMove(perform: can && editing.isEditing ? { from, to in if let i = from.first { drop(rows, i, to) } } : nil)
		default: ForEach(heading.children) { place($0, depth: 0) }
		}
	}
	private struct Row { var item: SidebarItem; var depth: Int }
	private func flat(_ items: [SidebarItem], _ depth: Int) -> [Row] {
		items.flatMap { item -> [Row] in [Row(item: item, depth: depth)] + (preferences.folded.contains(item.id.saved) ? [] : flat(item.children, depth + 1)) }
	}

	@ViewBuilder private func place(_ item: SidebarItem, depth: Int) -> some View {
		if let route = item.route {
			NavigationLink(value: route) { SidebarRow(item: item, depth: max(0, depth - 1), fold: fold(item)) }
				.contextMenu { if Favorite(route) != nil { PlaceMenu(route: route) } else if route == .inbox { Button("Process Inbox", systemImage: "tray.and.arrow.up") { present(.process) }.disabled((model.snapshot?.counts.inbox ?? 0) == 0) } }
				.accessibilityIdentifier("place")
		} else if case .area(let area) = item.id {
			SidebarRow(item: item, depth: 0, fold: fold(item))
				.contextMenu { Button("New Project Here…", systemImage: "folder.badge.plus") { present(.newProject(area: area, parent: nil)) }.disabled(!can) }
				.selectionDisabled()
		}
	}
	private func fold(_ item: SidebarItem) -> Binding<Bool>? { item.children.isEmpty ? nil : preferences.isFolded(item.id) }

	/// Puts a project beside the one it was dropped next to, in the same area and under the same parent.
	private func drop(_ rows: [Row], _ from: Int, _ to: Int) {
		guard case .project(let path)? = rows[from].item.route, to != from, to != from + 1, let s = model.snapshot else { return }
		func project(_ i: Int) -> Project? { rows.indices.contains(i) ? rows[i].item.project.flatMap { s.project($0.path) } : nil }
		func isUnder(_ p: Project) -> Bool { var at: Project? = p; while let now = at { if now.path == path { return true }; at = now.parentPath.flatMap { s.project($0) } }; return false }
		var changes: [String: JSONValue], place: JSONValue?
		if let next = project(to), !isUnder(next) {
			changes = next.parentPath.map { ["parent": .string($0)] } ?? ["area": next.area.json, "parent": .null]
			place = ["before": .string(next.path)]
		} else if let last = project(to - 1), !isUnder(last) {
			// The end of an area: after the outermost project there.
			var top = last
			while let up = top.parentPath.flatMap({ s.project($0) }) { top = up }
			guard top.path != path else { return }
			changes = ["area": top.area.json, "parent": .null]
			place = ["after": .string(top.path)]
		} else if rows.indices.contains(to - 1), case .area(let area) = rows[to - 1].item.id { changes = ["area": area.json, "parent": .null] } else { return }
		model.projects.update(path, changes, place: place)
	}
}

struct SidebarRow: View {
	let item: SidebarItem
	let depth: Int
	var fold: Binding<Bool>?
	private var color: Color {
		switch item.project?.urgency {
		case .late: .red
		case .soon: .dueSoon
		case nil: item.route == nil ? .secondary : .primary
		}
	}
	var body: some View {
		HStack(spacing: 8) {
			if let icon = item.icon { Image(systemName: Icon.name(lucide: icon)).foregroundStyle(.tint).modifier(IconWidth()) }
			Text(item.title).fontWeight(item.route == nil ? .medium : .regular).foregroundStyle(color)
				.opacity(item.project?.onHold == true || item.project?.notStarted == true ? 0.5 : 1)
			if item.project?.stalled == true { Image(systemName: "circle.fill").font(.system(size: 7)).foregroundStyle(.orange).accessibilityLabel("Stalled: no next action") }
			Spacer(minLength: 4)
			if item.overdue > 0 { Pill(count: item.overdue, color: .red, label: "overdue") }
			if item.dueToday > 0 { Pill(count: item.dueToday, color: .yellow, text: .black, label: "due today") }
			if item.count > 0 { Text("\(item.count)").font(.callout).monospacedDigit().foregroundStyle(.secondary) }
			if let fold {
				Button { withAnimation { fold.wrappedValue.toggle() } } label: {
					Image(systemName: "chevron.right").rotationEffect(.degrees(fold.wrappedValue ? 0 : 90)).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(width: 44, height: 32).contentShape(.rect)
				}.buttonStyle(.borderless).accessibilityLabel(fold.wrappedValue ? "Show what is in \(item.title)" : "Hide what is in \(item.title)")
			}
		}
		.padding(.leading, CGFloat(depth) * 18)
		.accessibilityElement(children: fold == nil ? .combine : .contain)
	}
}
struct Pill: View {
	let count: Int
	let color: Color
	var text = Color.white
	let label: String
	var body: some View {
		Text("\(count)").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(text).padding(.horizontal, 8).padding(.vertical, 2).background(color, in: .capsule).accessibilityLabel("\(count) \(label)")
	}
}

/// Lists to go to, then open tasks.
struct SearchResults: View {
	@Environment(AppModel.self) private var model
	let typed: String
	var body: some View {
		if let s = model.snapshot {
			let places = s.jump(typed), tasks = s.tasks(matching: typed)
			if places.isEmpty, tasks.isEmpty { Text("Nothing found.").foregroundStyle(.secondary) }
			if !places.isEmpty {
				Section("Go to") {
					ForEach(places.prefix(12), id: \.route) { p in
						Button { model.navigator.go(p.route) } label: {
							HStack { Image(systemName: s.place(p.route)?.symbol ?? "folder").foregroundStyle(.tint).modifier(IconWidth()); Text(p.title); Spacer(); Text(p.label).font(.footnote).foregroundStyle(.secondary) }.opacity(p.dimmed ? 0.6 : 1).contentShape(.rect)
						}.buttonStyle(.plain).accessibilityIdentifier("foundPlace")
					}
				}
			}
			if !tasks.isEmpty {
				Section("Tasks") {
					ForEach(tasks, id: \.key) { t in
						Button { if let id = model.store.tracker.id(t.key) { model.reveal(id) } } label: {
							VStack(alignment: .leading, spacing: 2) { Text(t.text); Text(s.placeName(t.ref.path)).font(.footnote).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
						}.buttonStyle(.plain).accessibilityIdentifier("foundTask")
					}
				}
			}
		}
	}
}
