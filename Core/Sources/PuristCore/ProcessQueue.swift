import Foundation

/// The order Process Inbox goes in: what Purist lists in the Inbox, each subtask in its own right after its parent.
public enum ProcessQueue {
	/// `skipped` leaves out only the task itself. `handled` is on its way out of the Inbox, so what is under it goes too.
	@MainActor
	public static func tasks(_ store: Store, skipped: Set<TaskID>, handled: Set<TaskID>) -> [TaskID] {
		guard let s = store.snapshot else { return [] }
		return tasks(s, store.tracker, skipped: skipped, gone: handled.union(store.closed.keys))
	}
	static func tasks(_ s: Snapshot, _ ids: TaskTracker, skipped: Set<TaskID>, gone: Set<TaskID>) -> [TaskID] {
		var out: [TaskID] = [], seen = Set<String>()
		func add(_ key: String) {
			guard seen.insert(key).inserted, let task = s.tasks[key], let id = ids.id(key), !gone.contains(id) else { return }
			if !skipped.contains(id) { out.append(id) }
			task.kids.forEach(add)
		}
		for section in s.views.inbox.sections { for row in section.rows { add(row.task) } }
		return out
	}
}

/// "2 subtasks · 1 note", as Purist counts them.
extension PuristTask {
	public var under: String {
		let tasks = children.filter { $0.kind == "task" }.count, notes = children.count - tasks
		return [(tasks, "subtask"), (notes, "note")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.joined(separator: " · ")
	}
}
