import Foundation

/// A task finished in this app. Purist no longer lists it, so this is all there is to show.
public struct ClosedRow: Hashable, Sendable {
	public var task: PuristTask
	public var standing: ListRow.Standing
	/// The task that was finished; the ones under it went with it.
	public var root: TaskID
	public var kids: [TaskID]
	/// What Purist needs to reopen it.
	public var closing: JSONValue?
	public var isDone = false
}

/// Everything the layout needs besides the view itself.
public struct ListState {
	public var snapshot: Snapshot
	public var ids: TaskTracker
	public var open: OpenState
	public var closed: [TaskID: ClosedRow]
	/// Tasks changed here since the last clean-up. Their rows stay where they are.
	public var touched: Set<TaskID>
	public init(snapshot: Snapshot, ids: TaskTracker, open: OpenState = OpenState(), closed: [TaskID: ClosedRow] = [:], touched: Set<TaskID> = []) {
		self.snapshot = snapshot; self.ids = ids; self.open = open; self.closed = closed; self.touched = touched
	}
}

extension ListState {
	/// The view as Purist has it now, except that rows finished or changed here stay where `before` had them.
	/// Without `before` (after a clean-up, or on arriving), only what belongs is listed.
	public func content(_ route: Route, after before: ListContent?) -> ListContent {
		var out = snapshot.content(route, open: open, ids: ids)
		func isClosed(_ id: TaskID) -> Bool { closed[id] != nil }
		// Finished here, though Purist may not know yet.
		out.items.removeAll { $0.row.map { $0.id.chain.contains(where: isClosed) } ?? false }
		guard let before, before.route == route else { return tidy(out) }

		let fresh = Dictionary(out.items.compactMap(\.row).map { ($0.id, $0) }) { a, _ in a }
		let oldSections = Set(before.items.map(\.section))
		let moved = Set(before.rows.map(\.id.task).filter { touched.contains($0) && !isClosed($0) && ids.key($0) != nil })
		// They go back in where they were. A due project opened since then is a new place, and keeps its own.
		out.items.removeAll { item in
			guard let r = item.row, r.id.chain.contains(where: moved.contains) else { return false }
			return !(r.id.section.contains("|") && !oldSections.contains(r.id.section))
		}
		for (i, item) in before.items.enumerated() {
			switch item {
			case .row(let row):
				guard isClosed(row.id.task) || moved.contains(row.id.task) else { continue }
				guard !out.items.contains(where: { $0.id == item.id }), isShown(row.id.chain.dropLast(), row.id.section, in: out) else { continue }
				let now = fresh[row.id]
				let block = rows(row.id, depth: now?.depth ?? row.depth, dimmed: now?.dimmed ?? row.dimmed, source: now?.source ?? row.source, crumb: now?.crumb ?? row.crumb, belongs: now != nil)
				keepHeading(of: i, in: before, &out)
				out.items.insert(contentsOf: block.map(ListItem.row), at: place(i, in: before, out))
			case .draft(let d):
				guard isShown(d.above[...], d.section, in: out) else { continue }
				keepHeading(of: i, in: before, &out)
				out.items.insert(item, at: place(i, in: before, out))
			default: continue
			}
		}
		return tidy(out)
	}

	private func isShown(_ above: ArraySlice<TaskID>, _ section: String, in out: ListContent) -> Bool {
		if above.isEmpty {
			// Under a due project that has been closed, or is gone.
			guard let bar = section.firstIndex(of: "|") else { return true }
			let path = String(section[section.index(after: bar)...]), key = String(section[..<bar])
			return out.items.contains { if case .dueProject(let d) = $0 { return d.open && d.project.path == path && d.section == key }; return false }
		}
		return out.items.contains { $0.row.map { $0.open && $0.id.section == section && $0.id.chain[...] == above } ?? false }
	}

	/// A row and what is open under it.
	private func rows(_ id: RowID, depth: Int, dimmed: Bool, source: String?, crumb: String?, belongs: Bool) -> [ListRow] {
		let gone = closed[id.task]
		guard let task = gone?.task ?? ids.key(id.task).flatMap({ snapshot.tasks[$0] }) else { return [] }
		var row = ListRow(id: id, task: task, depth: depth, dimmed: dimmed, source: source, crumb: crumb, open: open.tasks.contains(id.task) && !(task.kids.isEmpty && task.notes.isEmpty))
		row.standing = gone?.standing ?? (belongs ? .listed : .left)
		guard row.open else { return [row] }
		let kids = gone?.kids ?? task.kids.compactMap { ids.id($0) }.filter { closed[$0] == nil }
		return [row] + kids.filter { !id.chain.contains($0) }.flatMap { rows(RowID(section: id.section, chain: id.chain + [$0]), depth: depth + 1, dimmed: dimmed, source: nil, crumb: nil, belongs: belongs) }
	}

	/// Where the item that was at `i` goes now: after whatever is still there from above it.
	private func place(_ i: Int, in before: ListContent, _ out: ListContent) -> Int {
		let item = before.items[i]
		let chain = item.row?.id.chain ?? { if case .draft(let d) = item { return d.above + [-1] }; return [] }()
		for old in before.items[..<i].reversed() {
			guard var at = out.items.firstIndex(where: { $0.id == old.id }) else { continue }
			if let r = out.items[at].row, !(r.id.section == item.section && chain.starts(with: r.id.chain)) {
				// Not between that row and what has opened under it.
				while at + 1 < out.items.count, let next = out.items[at + 1].row, next.id.section == r.id.section, next.id.chain.starts(with: r.id.chain) { at += 1 }
			}
			return at + 1
		}
		return 0
	}

	/// A section that Purist no longer lists, because its last row was finished, keeps its heading while the row stays.
	private func keepHeading(of i: Int, in before: ListContent, _ out: inout ListContent) {
		let key = before.items[i].section.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
		guard let h = before.items.firstIndex(where: { $0.id == .header(key) }), !out.items.contains(where: { $0.id == .header(key) }) else { return }
		var at = place(h, in: before, out)
		// Past the rest of the section before it.
		if at > 0 { while at < out.items.count { if case .header = out.items[at] { break }; at += 1 } }
		out.items.insert(before.items[h], at: at)
	}

	/// "Nothing." only where there is nothing.
	private func tidy(_ content: ListContent) -> ListContent {
		var out = content
		let used = Set(out.items.compactMap { item -> String? in
			switch item {
			case .row, .dueProject, .draft: item.section.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
			default: nil
			}
		})
		out.items.removeAll { if case .nothing(let s) = $0 { return used.contains(s) }; return false }
		// A heading whose rows were all finished and cleaned up, before Purist's next answer leaves it out.
		var i = 0
		while i < out.items.count {
			if case .header(let s, _) = out.items[i], !used.contains(s), !out.items.contains(where: { $0.id == .nothing(s) }) { out.items.remove(at: i) } else { i += 1 }
		}
		return out
	}
}
