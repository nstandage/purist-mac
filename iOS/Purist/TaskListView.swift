import PuristCore
import SwiftUI

struct TaskListView: View {
	let route: Route
	var body: some View { TaskList(list: ListModel(route: route)).id(route) }
}

private struct TaskList: View {
	@Environment(AppModel.self) private var model
	@Environment(\.present) private var present
	@State var list: ListModel
	@State private var editing = EditMode.inactive
	private var route: Route { list.route }
	private var canChange: Bool { model.offline == nil }
	private var isWide: Bool { model.navigator.isWide }

	var body: some View {
		ScrollViewReader { scroll in
			List(selection: editing.isEditing ? $list.selected : nil) {
				if model.snapshot?.view(route)?.error == nil { rows } else {
					Label(model.snapshot?.view(route)?.error ?? "", systemImage: "exclamationmark.triangle").foregroundStyle(.red)
				}
			}
			.listStyle(.plain)
			.environment(\.editMode, $editing)
			.contentMargins(.bottom, 90, for: .scrollContent)
			.refreshable { await model.refresh() }
			.overlay { if list.content.items.isEmpty, model.snapshot?.view(route)?.error == nil { empty } }
			.onChange(of: list.scrollTo) { _, id in
				guard let id else { return }
				withAnimation { scroll.scrollTo(id, anchor: .center) }
				list.scrollTo = nil
			}
			.onChange(of: model.navigator.reveal) { list.refresh() }
		}
		.navigationTitle(model.snapshot?.place(route)?.name ?? list.content.title)
		.navigationBarTitleDisplayMode(.inline)
		.safeAreaInset(edge: .top, spacing: 0) { NoticeBar() }
		.overlay(alignment: .bottom) { if !editing.isEditing { FloatingBar(route: route) } }
		.toolbar { toolbar }
		.toolbar(editing.isEditing ? .hidden : .automatic, for: .tabBar)
		.onAppear { list.appear() }
		.onDisappear { list.disappear(); editing = .inactive }
	}

	private var empty: some View {
		ContentUnavailableView { Label(list.content.empty, systemImage: model.snapshot?.place(route)?.symbol ?? "tray") } actions: {
			if !model.isSetUp { Button("Open Settings") { present(.settings) }.buttonStyle(.borderedProminent) }
		}
	}

	private var rows: some View {
		ForEach(list.content.items) { item in
			Group {
				switch item {
				case .header(_, let title):
					Text(title).font(.headline).padding(.top, 10).listRowSeparator(.hidden, edges: .top).accessibilityAddTraits(.isHeader)
				case .nothing: Text("Nothing.").foregroundStyle(.tertiary)
				case .dueProject(let due):
					DueProjectRow(due: due) { withAnimation { list.toggle(project: due.project.path) } }
						.onTapGesture { model.navigator.go(.project(due.project.path)) }
						.accessibilityAddTraits(.isButton)
				case .draft(let new): DraftRow(row: new) { list.finishDraft(new, $0) }
				case .row(let row): task(row)
				}
			}
			.id(item.id)
			.selectionDisabled(item.row == nil)
			.moveDisabled(!list.canMove(item))
		}
		.onMove(perform: list.canReorder ? { list.move(from: $0, to: $1) } : nil)
	}

	@ViewBuilder private func task(_ row: ListRow) -> some View {
		let id = row.id.task, isOpen = row.standing == .listed || row.standing == .left
		TaskRow(row: row, today: list.today) { model.complete([id]) } onToggle: { withAnimation { list.toggle(id) } }
			.tag(row.id)
			.allowsHitTesting(!editing.isEditing)
			.onTapGesture { show(id) }
			.accessibilityElement(children: .contain)
			.accessibilityIdentifier("task")
			.accessibilityAction(named: "Details") { show(id) }
			.listRowBackground(list.found == id || (isWide && model.navigator.task == id) ? Color(.secondarySystemFill) : nil)
			.swipeActions(edge: .leading) {
				if isOpen, canChange {
					Button("Due", systemImage: "calendar") { present(.day(.due, [id])) }.tint(.blue)
					Button(row.task.priority == .high ? "Unflag" : "Flag", systemImage: row.task.priority == .high ? "flag.slash" : "flag") { model.toggleFlag([id]) }.tint(.orange)
				}
			}
			.swipeActions(edge: .trailing, allowsFullSwipe: false) {
				if isOpen, canChange {
					// No destructive role: it would take the row away before the question is answered.
					Button("Delete", systemImage: "trash") { model.delete([id]) }.tint(.red)
					Button("Move", systemImage: "folder") { present(.move([id])) }.tint(.indigo)
				}
			}
			.contextMenu { TaskMenu(ids: [id], row: row, list: list) }
	}
	private func show(_ id: TaskID) { if isWide { model.navigator.task = id } else { present(.details([id])) } }

	// MARK: Toolbar

	private var selectedTasks: [TaskID] { list.content.rows.filter { list.selected.contains($0.id) }.map(\.id.task).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }

	@ToolbarContentBuilder private var toolbar: some ToolbarContent {
		if editing.isEditing {
			ToolbarItem(placement: .confirmationAction) { Button("Done") { withAnimation { editing = .inactive; list.selected = [] } } }
			ToolbarItem(placement: .principal) { Text(list.selected.isEmpty ? "Select Tasks" : "\(selectedTasks.count) Selected").font(.headline) }
			ToolbarItemGroup(placement: .bottomBar) {
				let ids = selectedTasks, open = ids.filter { model.store.closed[$0] == nil }
				Button(open.isEmpty && !ids.isEmpty ? "Reopen" : "Complete", systemImage: "checkmark.circle") { finish { model.complete(ids) } }.disabled(ids.isEmpty)
				Spacer()
				Button("Move", systemImage: "folder") { present(.move(open)) }.disabled(open.isEmpty || !canChange)
				Spacer()
				Menu("Dates", systemImage: "calendar") {
					Button("Due…") { present(.day(.due, open)) }
					Button("Start…") { present(.day(.start, open)) }
					Button("Scheduled…") { present(.day(.scheduled, open)) }
				}.disabled(open.isEmpty || !canChange)
				Spacer()
				Button("Delete", systemImage: "trash") { finish { model.delete(open) } }.disabled(open.isEmpty || !canChange)
				Spacer()
				Menu("More", systemImage: "ellipsis.circle") { TaskMenu(ids: open, row: nil, list: list) }.disabled(open.isEmpty)
			}
		} else {
			if list.canCleanUp {
				ToolbarItem(placement: .primaryAction) { Button("Clean Up", systemImage: "sparkles") { withAnimation { list.cleanUp() } } }
			}
			ToolbarItem(placement: .primaryAction) { Menu("More", systemImage: "ellipsis.circle") { menu }.accessibilityIdentifier("listMenu") }
		}
	}
	private func finish(_ work: () -> Void) { work(); list.selected = [] }

	@ViewBuilder private var menu: some View {
		Button("Select", systemImage: "checkmark.circle") { withAnimation { editing = .active } }.disabled(list.content.rows.isEmpty)
		if route == .inbox {
			Button("Process Inbox", systemImage: "tray.and.arrow.up") { present(.process) }.disabled((model.snapshot?.counts.inbox ?? 0) == 0)
		}
		if route == .upcoming {
			Toggle("Show Start Dates", isOn: Binding { model.snapshot?.settings.showOnStartDay == true } set: { model.lists.setShowOnStartDay($0) }).disabled(!canChange)
		}
		PlaceMenu(route: route)
		Section { Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }.disabled(!model.canUndo) }
	}
}

/// What can be done with tasks, from a long press or while selecting.
struct TaskMenu: View {
	@Environment(AppModel.self) private var model
	@Environment(\.present) private var present
	let ids: [TaskID]
	let row: ListRow?
	let list: ListModel
	private var closed: Bool { row.map { $0.standing == .completed || $0.standing == .cancelled } ?? false }

	var body: some View {
		let tasks = ids.compactMap(model.actions.task), can = model.offline == nil
		if let why = model.offline { Section { Text(why) } }
		if closed { Button("Reopen", systemImage: "arrow.uturn.backward.circle") { model.complete(ids) } } else {
			Section {
				Button("Complete", systemImage: "checkmark.circle") { model.complete(ids) }
				if !tasks.isEmpty, tasks.allSatisfy({ $0.recurrence != nil }) { Button("Skip This Time", systemImage: "forward") { model.actions.skip(ids) }.disabled(!can) }
				Button("Cancel Task", systemImage: "xmark.circle") { model.cancel(ids) }.disabled(!can)
			}
			Section {
				Button(tasks.allSatisfy { $0.priority == .high } ? "Unflag" : "Flag", systemImage: "flag") { model.toggleFlag(ids) }
				Menu("Priority", systemImage: "exclamationmark") {
					ForEach(Priority.allCases, id: \.self) { p in
						Button { model.actions.edit(ids, TaskChanges(priority: p)) } label: {
							if tasks.allSatisfy({ $0.priority == p }) { Label(p.title, systemImage: "checkmark") } else { Text(p.title) }
						}
					}
				}
				Menu("Dates", systemImage: "calendar") {
					Button("Due…") { present(.day(.due, ids)) }
					Button("Start…") { present(.day(.start, ids)) }
					Button("Scheduled…") { present(.day(.scheduled, ids)) }
				}
				if row == nil { Button("Edit All…", systemImage: "slider.horizontal.3") { present(.details(ids)) } }
			}.disabled(!can)
			Section {
				if let row { Button("Add Below", systemImage: "text.badge.plus") { list.newTask(below: row.id) } }
				Button("Move to…", systemImage: "folder") { present(.move(ids)) }
				Button("Move Under…", systemImage: "arrow.turn.down.right") { present(.under(ids)) }
				if ids.count == 1 { Button("Turn into Project…", systemImage: "folder.badge.plus") { present(.turnIntoProject(ids[0])) } }
			}.disabled(!can)
			if ids.count == 1, let task = tasks.first {
				Section {
					if let route = model.snapshot?.route(ofNote: task.ref.path), route != list.route { Button("Go to \(model.snapshot?.placeName(task.ref.path) ?? "Project")", systemImage: "arrow.right.circle") { model.reveal(ids[0]) } }
					Button("Open in Obsidian", systemImage: "arrow.up.forward.app") { model.openInObsidian(task.ref.path) }
				}
			}
			Section { Button("Delete", systemImage: "trash", role: .destructive) { model.delete(ids) }.disabled(!can) }
		}
	}
}

/// What can be done with a project, tag or perspective, from its list or a long press in the sidebar.
struct PlaceMenu: View {
	@Environment(AppModel.self) private var model
	@Environment(\.present) private var present
	let route: Route
	var body: some View {
		let can = model.offline == nil
		if let f = Favorite(route), let s = model.snapshot {
			Button(s.isFavorite(f) ? "Remove from Favorites" : "Add to Favorites", systemImage: s.isFavorite(f) ? "star.slash" : "star") { model.lists.toggle(f) }.disabled(!can)
		}
		switch route {
		case .project(let path):
			if let p = model.snapshot?.project(path) {
				Button("Project Details", systemImage: "info.circle") { if model.navigator.isWide { model.navigator.go(route) } else { present(.project(path)) } }
				Button("New Project Beside It…", systemImage: "folder.badge.plus") { present(.newProject(area: p.area, parent: p.parentPath)) }.disabled(!can)
				Button("Open in Obsidian", systemImage: "arrow.up.forward.app") { model.openInObsidian(path) }
			}
		case .perspective(let id):
			if let p = model.snapshot?.perspectives.first(where: { $0.id == id }) {
				Button("Edit Perspective…", systemImage: "slider.horizontal.3") { present(.perspective(p)) }.disabled(!can)
				Button("Delete Perspective…", systemImage: "trash", role: .destructive) { Alerts.ask(.deleting(p)) { model.lists.delete(p) { if $0 { model.navigator.left(route) } } } }.disabled(!can)
			}
		default: EmptyView()
		}
	}
}

/// What is wrong, above the list.
struct NoticeBar: View {
	@Environment(AppModel.self) private var model
	@Environment(\.present) private var present
	var body: some View {
		VStack(spacing: 0) {
			if !model.attention.isEmpty {
				Button { present(.attention) } label: {
					line("exclamationmark.triangle.fill", "\(model.attention.count == 1 ? "One change" : "\(model.attention.count) changes") did not go through.", more: true)
				}.buttonStyle(.plain).accessibilityIdentifier("attentionNotice")
			}
			if let notice = model.notice { line("wifi.exclamationmark", notice, more: false).accessibilityIdentifier("notice") }
		}
	}
	private func line(_ symbol: String, _ text: String, more: Bool) -> some View {
		HStack(alignment: .firstTextBaseline) {
			Image(systemName: symbol).foregroundStyle(.orange)
			Text(text).frame(maxWidth: .infinity, alignment: .leading)
			if more { Image(systemName: "chevron.right").foregroundStyle(.secondary) }
		}
		.font(.footnote).padding(.horizontal).padding(.vertical, 8).background(.bar).contentShape(.rect)
		.accessibilityElement(children: .combine)
	}
}

/// The add button, and what was just done with its Undo.
struct FloatingBar: View {
	@Environment(AppModel.self) private var model
	@Environment(\.present) private var present
	var route: Route?
	var body: some View {
		HStack(alignment: .bottom, spacing: 12) {
			ZStack { ToastView() }.frame(maxWidth: .infinity, alignment: .leading)
			Button { if let route, case .project = route { present(.quickAddTo(route)) } else { present(.quickAdd) } } label: {
				Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(.white).frame(width: 54, height: 54).background(.tint, in: .circle).shadow(color: .black.opacity(0.2), radius: 6, y: 3)
			}.accessibilityLabel("Add Task").accessibilityIdentifier("add")
		}
		.padding(.horizontal, 16).padding(.bottom, 14)
	}
}
struct ToastView: View {
	@Environment(AppModel.self) private var model
	var body: some View {
		if let toast = model.toast {
			HStack(spacing: 12) {
				Text(toast.text).lineLimit(2)
				if toast.undo { Button("Undo") { model.undo() }.fontWeight(.semibold).accessibilityIdentifier("undo") }
			}
			.font(.subheadline).padding(.horizontal, 16).padding(.vertical, 12).background(.regularMaterial, in: .capsule).shadow(color: .black.opacity(0.12), radius: 5, y: 2)
			.transition(.opacity)
			.accessibilityElement(children: .contain)
		}
	}
}
