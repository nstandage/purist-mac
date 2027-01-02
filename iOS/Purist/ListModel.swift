import PuristCore
import SwiftUI

/// One list on screen: what is open in it, and which rows are staying put.
@MainActor @Observable
final class ListModel {
	let route: Route
	private(set) var content: ListContent
	private(set) var today = Day.today()
	/// Rows are here only because they were finished or changed here.
	private(set) var canCleanUp = false
	var selected: Set<RowID> = []
	/// The row to bring into view.
	var scrollTo: ListItem.ID?
	/// Marked for a moment after something led to it.
	private(set) var found: TaskID?
	@ObservationIgnored private var open = OpenState()
	@ObservationIgnored private var touched: Set<TaskID> = []
	@ObservationIgnored private var shown: ListContent?
	@ObservationIgnored private var draftSpot = Spot.inbox
	@ObservationIgnored private var observer: UUID?
	private var model: AppModel { .shared }
	private var store: Store { model.store }

	init(route: Route) {
		self.route = route
		content = ListContent(route: route, title: "", empty: "")
	}

	func appear() {
		guard observer == nil else { return }
		observer = store.observe { [weak self] _ in self?.refresh() }
		model.add(self)
		refresh()
	}
	/// Leaving the list cleans it up.
	func disappear() {
		if let observer { store.stopObserving(observer) }
		observer = nil
		model.remove(self)
		touched = []
		shown = nil
		selected = []
		found = nil
	}

	func toggle(_ id: TaskID) { if open.tasks.remove(id) == nil { open.tasks.insert(id) }; refresh() }
	func toggle(project path: String) { if open.projects.remove(path) == nil { open.projects.insert(path) }; refresh() }
	#if DEV
	func openEverything() { open.tasks = Set(store.tracker.ids.values); open.projects = Set(store.snapshot?.projects.map(\.path) ?? []); refresh() }
	#endif
	func touch(_ ids: [TaskID]) { touched.formUnion(ids); refresh() }
	func cleanUp() { touched = []; shown = nil; refresh() }

	func refresh() {
		guard let snapshot = store.snapshot else {
			let why = store.reach.problem.map { "\($0)\n\nThere is nothing saved to show yet." } ?? (model.isSetUp ? "Reading your tasks…" : HTTPClient.noServer)
			content = ListContent(route: route, title: "Purist", empty: why)
			return
		}
		reveal(snapshot)
		let new = ListState(snapshot: snapshot, ids: store.tracker, open: open, closed: store.closed, touched: touched).content(route, after: shown)
		shown = new
		if content != new { content = new }
		if today != snapshot.today { today = snapshot.today }
		let ids = Set(new.rows.map(\.id))
		if !selected.isSubset(of: ids) { selected.formIntersection(ids) }
		let extra = new.rows.contains { $0.standing != .listed }
		if canCleanUp != extra { canCleanUp = extra }
	}
	/// Opens what a task is under, and goes to it.
	private func reveal(_ s: Snapshot) {
		guard let id = model.navigator.reveal, let key = store.tracker.key(id), let task = s.tasks[key], s.route(ofNote: task.ref.path) == route else { return }
		model.navigator.reveal = nil
		var up = task.parent
		while let key = up { if let p = store.tracker.id(key) { open.tasks.insert(p) }; up = s.tasks[key]?.parent }
		found = id
		if model.navigator.isWide { model.navigator.task = id }
		Task {
			try? await Task.sleep(for: .milliseconds(350))
			scrollTo = content.rows.first { $0.id.task == id }.map { .row($0.id) }
			try? await Task.sleep(for: .seconds(2))
			if found == id { found = nil }
		}
	}

	// MARK: New tasks in the list

	var isDrafting: Bool { content.items.contains { if case .draft = $0 { return true }; return false } }
	func newTask(below row: RowID) {
		guard var now = shown else { return }
		let new = now.insertDraft(beside: row, above: false)
		draftSpot = new.spot
		shown = now
		content = now
		scrollTo = .draft(new.row.id)
	}
	func finishDraft(_ row: NewRow, _ typed: String) {
		func drop() {
			shown?.items.removeAll { $0.id == .draft(row.id) }
			model.journal.set("new", nil)
			refresh()
		}
		let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !text.isEmpty else { return drop() }
		model.actions.add(text, at: draftSpot) { [self] id in
			guard let id, let task = model.actions.task(id), let i = shown?.items.firstIndex(where: { $0.id == .draft(row.id) }) else { return drop() }
			model.journal.set("new", nil)
			// In this place even if it doesn't belong in the view, until the next clean-up.
			shown?.items.removeAll { $0.row?.id.task == id }
			let at = min(i, shown?.items.firstIndex { $0.id == .draft(row.id) } ?? i)
			shown?.items[at] = .row(ListRow(id: RowID(section: row.section, chain: row.above + [id]), task: task, depth: row.depth, dimmed: false, source: nil, crumb: nil, open: false))
			touched.insert(id)
			refresh()
		}
	}

	// MARK: Order

	/// Whether rows can be dragged to another place: only where the order is the note's own.
	var canReorder: Bool {
		switch route {
		case .inbox, .project: return model.offline == nil
		default: return false
		}
	}
	func canMove(_ item: ListItem) -> Bool {
		guard canReorder, let r = item.row, r.standing == .listed else { return false }
		return r.task.ref.path == note
	}
	private var note: String {
		if case .project(let path) = route { return path }
		return store.snapshot?.settings.inboxFile ?? ""
	}
	func move(from: IndexSet, to: Int) {
		let ids = from.compactMap { content.items[$0].row?.id.task }
		guard !ids.isEmpty, let spot = content.spot(at: to, on: false, inbox: note) else { return refresh() }
		if case .before(let id) = spot, ids.contains(id) { return }
		if case .after(let id) = spot, ids.contains(id) { return }
		// Not into something under it.
		if content.items.indices.contains(to), let chain = content.items[to].row?.id.chain, chain.dropLast().contains(where: ids.contains) { return refresh() }
		touched.subtract(ids)
		// Shown in its new place while Purist does it.
		var items = content.items
		items.move(fromOffsets: from, toOffset: to)
		content.items = items
		model.actions.move(ids, to: spot, stay: false)
	}
}
