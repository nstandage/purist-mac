import Foundation

/// A task's identity in this app. Purist names tasks by note and line, and lines move.
public typealias TaskID = Int

/// Follows tasks from one snapshot to the next, so a refresh keeps the selection, open triangles, rows
/// that are staying put and a field being edited on the same task.
public struct TaskTracker: Sendable {
	public private(set) var ids: [String: TaskID] = [:]
	private var tasks: [String: PuristTask] = [:]
	private var next = 1
	/// Tasks that are about to come back from an undo, as they were.
	private var returning: [TaskID: PuristTask] = [:]

	public init() {}

	public func task(_ id: TaskID) -> PuristTask? { ids.first { $0.value == id }.flatMap { tasks[$0.key] } }

	func isUpToDate(with new: [String: PuristTask]) -> Bool { returning.isEmpty && ids.count == new.count }
	/// Stops following tasks that were finished here, so a repeating task's next occurrence is not taken for the finished one.
	public mutating func release(_ gone: Set<TaskID>) {
		for (key, id) in ids where gone.contains(id) { ids[key] = nil; tasks[key] = nil }
	}
	/// These are open again: the same lines, wherever they are now.
	public mutating func expectBack(_ back: [TaskID: PuristTask]) { returning.merge(back) { $1 } }

	public func id(_ key: String) -> TaskID? { ids[key] }
	public func key(_ id: TaskID) -> String? { ids.first { $0.value == id }?.key }

	/// `known` maps old keys to new ones where a write has said what became of a task.
	public mutating func update(to new: [String: PuristTask], known: [String: String] = [:]) {
		var result: [String: TaskID] = [:]
		var used = Set<String>()
		func take(_ old: String, _ now: String) {
			guard let id = ids[old], result[now] == nil, !used.contains(old) else { return }
			result[now] = id
			used.insert(old)
		}
		for (old, now) in known where new[now] != nil { take(old, now) }
		for (id, was) in returning.sorted(by: { $0.key < $1.key }) where !ids.values.contains(id) {
			// Not a line that is already followed as another task.
			let same = new.values.filter { $0.ref.path == was.ref.path && $0.ref.raw == was.ref.raw && result[$0.key] == nil && (ids[$0.key] == nil || tasks[$0.key]?.ref.raw != was.ref.raw) }
			if let now = same.min(by: { abs($0.ref.line - was.ref.line) < abs($1.ref.line - was.ref.line) }) { result[now.key] = id; returning[id] = nil }
		}

		let before = Dictionary(grouping: tasks.values.filter { !used.contains($0.key) }, by: \.ref.path)
		let after = Dictionary(grouping: new.values.filter { result[$0.key] == nil }, by: \.ref.path)
		var leftOld: [PuristTask] = [], leftNew: [PuristTask] = []
		for path in Set(before.keys).union(after.keys) {
			var old = (before[path] ?? []).sorted { $0.ref.line < $1.ref.line }
			var now = (after[path] ?? []).sorted { $0.ref.line < $1.ref.line }
			// The same line, nearest first. Then the same place, if only its wording changed. Then the same title.
			func pass(_ same: (PuristTask, PuristTask) -> Bool) {
				var pairs: [(distance: Int, old: Int, new: Int)] = []
				for (i, a) in old.enumerated() { for (j, b) in now.enumerated() where same(a, b) { pairs.append((abs(a.ref.line - b.ref.line), i, j)) } }
				var goneOld = Set<Int>(), goneNew = Set<Int>()
				for p in pairs.sorted(by: { ($0.distance, $0.old, $0.new) < ($1.distance, $1.old, $1.new) }) where !goneOld.contains(p.old) && !goneNew.contains(p.new) {
					take(old[p.old].key, now[p.new].key)
					goneOld.insert(p.old); goneNew.insert(p.new)
				}
				old = old.enumerated().filter { !goneOld.contains($0.offset) }.map(\.element)
				now = now.enumerated().filter { !goneNew.contains($0.offset) }.map(\.element)
			}
			pass { $0.ref.raw == $1.ref.raw }
			pass { $0.text == $1.text }
			// Reworded in place, only when nothing was added or removed: otherwise a new task could take over a finished one's row.
			if old.count == now.count { pass { $0.ref.line == $1.ref.line } }
			leftOld += old
			leftNew += now
		}
		// Moved to another note, unchanged, and only one it could be.
		let oldByText = Dictionary(grouping: leftOld) { $0.ref.raw.trimmingCharacters(in: .whitespaces) }
		let newByText = Dictionary(grouping: leftNew) { $0.ref.raw.trimmingCharacters(in: .whitespaces) }
		for (raw, was) in oldByText where was.count == 1 { if let now = newByText[raw], now.count == 1 { take(was[0].key, now[0].key) } }

		for key in new.keys.sorted() where result[key] == nil {
			result[key] = next
			next += 1
		}
		ids = result
		tasks = new
	}
}
