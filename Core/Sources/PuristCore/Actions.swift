import Foundation

/// Fields to change on a task. A missing one is left alone.
public struct TaskChanges: Hashable, Sendable {
	public var text: String?
	public var priority: Priority?
	/// `.some(nil)` clears it.
	public var due: String??
	public var start: String??
	public var scheduled: String??
	public var recurrence: String??
	public init(text: String? = nil, priority: Priority? = nil, due: String?? = nil, start: String?? = nil, scheduled: String?? = nil, recurrence: String?? = nil) {
		self.text = text; self.priority = priority; self.due = due; self.start = start; self.scheduled = scheduled; self.recurrence = recurrence
	}
	public var isEmpty: Bool { self == TaskChanges() }
	var json: JSONValue {
		var o: [String: JSONValue] = [:]
		if let text { o["text"] = .string(text) }
		if let priority { o["priority"] = priority == .none ? .null : .string(priority.rawValue) }
		if let due { o["due"] = due.json }
		if let start { o["start"] = start.json }
		if let scheduled { o["scheduled"] = scheduled.json }
		if let recurrence { o["recurrence"] = recurrence.json }
		return .object(o)
	}
	func apply(to t: inout PuristTask) {
		if let text { t.text = text; t.parts = nil }
		if let priority { t.priority = priority }
		if let due { if t.effectiveDue == t.due { t.effectiveDue = due }; t.due = due }
		if let start { if t.effectiveStart == t.start { t.effectiveStart = start }; t.start = start }
		if let scheduled { t.scheduled = scheduled }
		if let recurrence { t.recurrence = recurrence }
	}
}

public enum TaskDate: Hashable, Sendable {
	case start, due, scheduled
	var path: KeyPath<PuristTask, String?> { switch self { case .start: \.start; case .due: \.due; case .scheduled: \.scheduled } }
	func changes(_ day: String?) -> TaskChanges {
		switch self {
		case .start: TaskChanges(start: .some(day))
		case .due: TaskChanges(due: .some(day))
		case .scheduled: TaskChanges(scheduled: .some(day))
		}
	}
}

public enum Spot: Hashable, Sendable {
	case inbox
	case project(String)
	case before(TaskID), after(TaskID), under(TaskID)
}

/// Everything the lists can do. Each change is shown at once, sent in order, and put right if Purist refuses it.
@MainActor
public final class Actions {
	public struct Step { public var changeID: String; public var label: String; var closed: [TaskID] }

	private let store: Store
	private let outbox: Outbox
	private var last: Task<Void, Never>?
	/// Completions waiting in the queue, and the tasks they finish.
	private var queued: [UUID: [TaskID]] = [:]
	private var running = 0
	/// Dates asked for that the lists may not show yet, so pressing “+1 day” three times quickly adds three.
	private var asked: [DateKey: (day: String?, token: UUID)] = [:]
	private struct DateKey: Hashable { var id: TaskID; var field: TaskDate }
	public private(set) var undoSteps: [Step] = [] { didSet { onSteps(oldValue.count < undoSteps.count ? undoSteps.last : nil) } }
	/// The changes that can be undone have changed. Given the newest when one was added.
	public var onSteps: (Step?) -> Void = { _ in }
	/// Something went wrong: a title and why.
	public var onProblem: (String, String) -> Void = { _, _ in }
	/// Purist did it, with something to add.
	public var onMessage: (String) -> Void = { _ in }
	/// These changed here, so their rows stay put.
	public var onTouched: ([TaskID]) -> Void = { _ in }

	public init(store: Store, outbox: Outbox) { self.store = store; self.outbox = outbox }

	// MARK: Helpers

	public func task(_ id: TaskID) -> PuristTask? { store.closed[id]?.task ?? store.tracker.key(id).flatMap { store.snapshot?.tasks[$0] } }
	private func ref(_ id: TaskID) -> TaskRef? { store.tracker.key(id).flatMap { store.snapshot?.tasks[$0]?.ref } }

	/// Leaves out tasks that are under another one in the list: they go with it.
	public func roots(_ ids: [TaskID]) -> [TaskID] {
		let all = Set(ids)
		var seen = Set<TaskID>()
		return ids.filter { id in
			guard seen.insert(id).inserted else { return false }
			var up = task(id)?.parent
			while let key = up {
				if let p = store.tracker.id(key), all.contains(p) { return false }
				up = store.snapshot?.tasks[key]?.parent
			}
			return true
		}
	}
	/// Open tasks under these, at any depth.
	public func under(_ ids: [TaskID]) -> Int {
		func count(_ key: String) -> Int { (store.snapshot?.tasks[key]?.kids ?? []).reduce(0) { $0 + 1 + count($1) } }
		return roots(ids).compactMap(store.tracker.key).reduce(0) { $0 + count($1) }
	}
	/// Lines under these: subtasks and notes.
	public func linesUnder(_ ids: [TaskID]) -> Int { roots(ids).compactMap { task($0)?.children.count }.reduce(0, +) }

	/// Runs after everything asked for before it.
	private func inTurn(_ work: @escaping @MainActor () async -> Void) {
		let before = last
		running += 1
		last = Task { 
			await before?.value
			// Two quick changes to one task: the second needs its line as the first left it.
			if store.isStale { await store.refresh() }
			await work()
			running -= 1
	 }
	}
	/// Until every change so far has been made or refused, and the lists read again.
	public func settled() async {
		while running > 0 { await last?.value }
		await store.refresh()
	}

	private func title(_ ids: [TaskID]) -> String { ids.count == 1 ? task(ids[0])?.text ?? "Task" : "\(ids.count) tasks" }

	/// Sends one change and takes care of what every kind needs. `redo` puts the lists right after a refusal.
	@discardableResult
	private func send(_ method: String, _ params: JSONValue, title: String, what: String, closed: [TaskID] = [], undoable: Bool = true, keep: Bool = false, refused: ((PuristError) -> Bool)? = nil) async -> JSONValue? {
		switch await outbox.perform(OutboxItem(method: method, params: params, title: title, detail: what, waits: false, keep: keep)) {
		case .success(let answer):
			let result = answer.json
			if undoable, let id = result["changeId"]?.string { undoSteps.append(Step(changeID: id, label: result["label"]?.string ?? what, closed: closed)) }
			if let said = result["message"]?.string, !said.isEmpty { onMessage(said) }
			store.didWrite()
			return result
		case .failure(let why):
			store.didWrite()
			if case .refused(let e) = why, refused?(e) == true { return nil }
			onProblem(keep ? "“\(title)” was not saved" : "“\(title)” was not changed", why.localizedDescription + (keep ? " What you typed is under Needs Attention." : ""))
			return nil
		}
	}
	private func refs(_ ids: [TaskID]) -> JSONValue? {
		let found = ids.compactMap(ref)
		return found.count == ids.count && !ids.isEmpty ? .array(found.map(\.json)) : nil
	}
	private func gone(_ title: String) { onProblem("“\(title)” was not changed", "It is no longer where it was. The list has been read again."); store.refreshSoon() }

	/// Why nothing but completing can be done now, or nil.
	public var offline: String? { store.reach.problem ?? blocked }
	/// Why Purist takes no changes, when it can be reached.
	public var blocked: String?
	var confirmsSubtasks: Bool { store.snapshot?.settings.confirmSubtasks ?? true }
	private func isOnline() -> Bool {
		guard let why = offline else { return true }
		onProblem(store.reach.problem == nil ? "Changes are turned off" : "Not while \(store.bridge.words.peer) can’t be reached", "\(why) You can still read the lists, complete tasks and add new ones.")
		return false
	}

	// MARK: Finishing

	public func complete(_ ids: [TaskID]) {
		let ids = roots(ids).filter { store.closed[$0] == nil }
		guard !ids.isEmpty else { return }
		store.close(ids, as: .completed)
		onTouched(ids)
		// With anything still waiting, this waits its turn behind it.
		if offline != nil || !outbox.waiting.filter(\.waits).isEmpty { return queue(ids) }
		inTurn { [self] in
			guard let r = refs(ids) else { store.reopen(ids); return gone(title(ids)) }
			let item = OutboxItem(method: "tasks.complete", params: ["refs": r], title: title(ids), detail: "Complete", waits: true)
			switch await outbox.perform(item) {
			case .success(let answer): finish(ids, answer.json)
			case .failure(.queued): queued[item.id] = ids
			case .failure(let why):
				store.reopen(ids)
				store.didWrite()
				onProblem("“\(title(ids))” was not completed", why.localizedDescription)
			}
		}
	}
	private func finish(_ ids: [TaskID], _ result: JSONValue) {
		let closings = result["closed"]?.array ?? []
		for (i, id) in ids.enumerated() {
			let raw = task(id)?.ref.raw
			// In the order asked for, unless some were in one note and came back grouped.
			let mine = closings.indices.contains(i) && closings[i]["was"]?.string == raw ? closings[i] : closings.first { $0["was"]?.string == raw }
			store.didClose(id, with: mine)
		}
		if let change = result["changeId"]?.string { undoSteps.append(Step(changeID: change, label: result["label"]?.string ?? "Complete", closed: ids)) }
		store.didWrite()
	}
	private func queue(_ ids: [TaskID]) {
		let refs = ids.compactMap { task($0)?.ref.json }
		guard refs.count == ids.count else { store.reopen(ids); return gone(title(ids)) }
		let item = OutboxItem(method: "tasks.complete", params: ["refs": .array(refs)], title: title(ids), detail: "Complete", waits: true)
		queued[item.id] = ids
		do { try outbox.enqueue([item]) } catch {
			queued[item.id] = nil
			store.reopen(ids)
			onProblem("“\(title(ids))” was not completed", "It could not be saved on \(store.bridge.words.device): \(error.localizedDescription)")
		}
	}
	/// Call for each change the queue has made.
	public func queueFinished(_ item: OutboxItem, _ answer: Answer) {
		guard item.waits else { return }
		if let ids = queued.removeValue(forKey: item.id) { return finish(ids, answer.json) }
		if let id = answer.json["changeId"]?.string { undoSteps.append(Step(changeID: id, label: answer.json["label"]?.string ?? "Add task", closed: [])) }
		store.didWrite()
	}
	public func queueStuck(_ item: OutboxItem) {
		if let ids = queued.removeValue(forKey: item.id) { store.reopen(ids); store.didWrite() }
	}
	/// After the app opens: tasks whose completion is still waiting are shown ticked.
	public func showQueued() {
		for item in outbox.waiting where item.method == "tasks.complete" && queued[item.id] == nil {
			let refs = (item.params["refs"]?.array ?? item.params["ref"].map { [$0] } ?? []).compactMap { try? $0.decode(TaskRef.self) }
			let ids = refs.compactMap { ref in store.snapshot?.tasks[ref.key]?.ref.raw == ref.raw ? store.tracker.id(ref.key) : nil }
			guard !ids.isEmpty, ids.count == refs.count else { continue }
			queued[item.id] = ids
			store.close(ids, as: .completed)
		}
	}

	public func cancel(_ ids: [TaskID]) {
		let ids = roots(ids).filter { store.closed[$0] == nil }
		guard !ids.isEmpty, isOnline() else { return }
		store.close(ids, as: .cancelled)
		onTouched(ids)
		inTurn { [self] in
			guard let r = refs(ids) else { store.reopen(ids); return gone(title(ids)) }
			switch await outbox.perform(OutboxItem(method: "tasks.cancel", params: ["refs": r], title: title(ids), detail: "Cancel", waits: false)) {
			case .success(let answer): finish(ids, answer.json)
			case .failure(let why):
				store.reopen(ids)
				store.didWrite()
				onProblem("“\(title(ids))” was not cancelled", why.localizedDescription)
			}
		}
	}

	/// Moves repeating tasks to their next date, counted from the one they have. Purist works it out, so the rows change once it answers.
	public func skip(_ ids: [TaskID]) {
		let ids = roots(ids).filter { store.closed[$0] == nil }
		guard !ids.isEmpty, isOnline() else { return }
		onTouched(ids)
		inTurn { [self] in
			guard let r = refs(ids) else { return gone(title(ids)) }
			let old = ids.compactMap(ref)
			guard let result = await send("tasks.skip", ["refs": r], title: title(ids), what: "Skip") else { return }
			follow(old, result)
		}
	}

	/// Opens finished tasks again.
	public func reopen(_ ids: [TaskID]) {
		let ids = Array(Set(ids.compactMap { store.closed[$0]?.root }))
		guard !ids.isEmpty else { return }
		// Still waiting here: Purist never needs to know.
		for (item, mine) in queued where mine.contains(where: ids.contains) && outbox.withdraw(item) {
			queued[item] = nil
			store.reopen(mine.filter(ids.contains))
			let rest = mine.filter { !ids.contains($0) }
			if !rest.isEmpty { queue(rest) }
		}
		if let (_, mine) = queued.first(where: { $0.value.contains(where: ids.contains) }) {
			return onProblem("“\(title(mine.filter(ids.contains)))” was not reopened", "Completing it has been sent, but not answered yet. Try again once it has.")
		}
		inTurn { [self] in
			for kind in [ListRow.Standing.completed, .cancelled] {
				let mine = ids.filter { store.closed[$0]?.standing == kind }
				guard !mine.isEmpty else { continue }
				guard isOnline() else { return }
				let closings = mine.compactMap { store.closed[$0]?.closing }
				guard closings.count == mine.count else { return onProblem("“\(title(mine))” was not reopened", "Reopen it in Obsidian.") }
				if await send(kind == .completed ? "tasks.uncomplete" : "tasks.uncancel", ["closed": .array(closings)], title: title(mine), what: "Reopen") != nil { store.reopen(mine); store.didWrite() }
			}
		}
	}

	// MARK: Changing

	public func edit(_ ids: [TaskID], _ changes: TaskChanges, notes: (new: String, old: String)? = nil) {
		let ids = ids.filter { store.closed[$0] == nil }
		guard !ids.isEmpty, !changes.isEmpty || notes != nil, isOnline() else { return }
		onTouched(ids)
		for (field, value) in [(TaskDate.due, changes.due), (.start, changes.start), (.scheduled, changes.scheduled)] where value != nil { for id in ids { asked[DateKey(id: id, field: field)] = nil } }
		let keys = Set(ids.compactMap(store.tracker.key))
		store.showEarly { s in for k in keys { if var t = s.tasks[k] { changes.apply(to: &t); s.tasks[k] = t } } }
		inTurn { [self] in
			guard let r = refs(ids) else { return gone(title(ids)) }
			let old = ids.compactMap(ref)
			var p: [String: JSONValue] = ["refs": r]
			if !changes.isEmpty { p["changes"] = changes.json }
			if let notes { p["notes"] = .string(notes.new); p["notesWere"] = .string(notes.old) }
			guard let result = await send("tasks.edit", .object(p), title: changes.text ?? title(ids), what: notes.map { "Edit note:\n\($0.new)" } ?? "Edit", keep: changes.text != nil || notes != nil) else { return }
			follow(old, result)
		}
	}
	/// Changes one date of each task, counting from its own. Tasks that end up on different days are changed, and undone, a day at a time.
	public func change(_ field: TaskDate, of ids: [TaskID], _ change: DayChange, today: String = Day.today()) {
		guard !ids.isEmpty, isOnline() else { return }
		var groups: [(day: String?, ids: [TaskID])] = []
		for id in ids where store.closed[id] == nil {
			guard let task = task(id) else { continue }
			let was = asked[DateKey(id: id, field: field)].map(\.day) ?? task[keyPath: field.path]
			let now = change.apply(to: was, today: today)
			guard now != was else { continue }
			if let i = groups.firstIndex(where: { $0.day == now }) { groups[i].ids.append(id) } else { groups.append((now, [id])) }
		}
		for g in groups {
			edit(g.ids, field.changes(g.day))
			let token = UUID(), keys = g.ids.map { DateKey(id: $0, field: field) }
			for k in keys { asked[k] = (g.day, token) }
			inTurn { [self] in
				guard keys.contains(where: { asked[$0]?.token == token }) else { return }
				await store.refresh()
				for k in keys where asked[k]?.token == token { asked[k] = nil }
			}
		}
	}
	/// Tells the store which line each task is on now.
	private func follow(_ old: [TaskRef], _ result: JSONValue) {
		let now = (result["tasks"]?.array ?? []).compactMap { try? $0["ref"]?.decode(TaskRef.self) }
		if now.count == old.count { for (a, b) in zip(old, now) { store.expect(a.key, became: b.key) } }
	}

	private func params(_ spot: Spot) -> [String: JSONValue]? {
		func beside(_ place: String, _ id: TaskID) -> [String: JSONValue]? { ref(id).map { ["position": ["where": .string(place), "ref": $0.json]] } }
		return switch spot {
		case .inbox: ["projectPath": .null]
		case .project(let path): ["projectPath": .string(path)]
		case .before(let id): beside("before", id)
		case .after(let id): beside("after", id)
		case .under(let id): beside("under", id)
		}
	}
	/// `stay` keeps the rows where they are, for a move out of the list. A drag within it shows the new order.
	public func move(_ ids: [TaskID], to spot: Spot, stay: Bool = true) {
		let ids = roots(ids).filter { store.closed[$0] == nil }
		guard !ids.isEmpty, isOnline() else { return }
		if stay { onTouched(ids) }
		inTurn { [self] in
			guard let r = refs(ids), var p = params(spot) else { return gone(title(ids)) }
			let old = ids.compactMap(ref)
			p["refs"] = r
			guard let result = await send("tasks.move", .object(p), title: title(ids), what: "Move") else { return }
			if ids.count == 1, let was = task(ids[0])?.text, let now = (result["tasks"]?.array ?? []).first(where: { $0["text"]?.string == was }).flatMap({ try? $0["ref"]?.decode(TaskRef.self) }) {
				store.expect(old[0].key, became: now.key)
			}
		}
	}

	public func delete(_ ids: [TaskID], then: @escaping () -> Void = {}) {
		let ids = roots(ids).filter { store.closed[$0] == nil }
		guard !ids.isEmpty, isOnline() else { return then() }
		inTurn { [self] in
			guard let r = refs(ids) else { gone(title(ids)); return then() }
			await send("tasks.delete", ["refs": r, "includeChildren": true], title: title(ids), what: "Delete")
			await store.refresh()
			then()
		}
	}
	/// Makes changes to a task and then moves it, stopping if the changes are refused. For Process Inbox.
	/// Calls back once the lists show it.
	public func file(_ id: TaskID, _ changes: TaskChanges, to spot: Spot?, then: @escaping (Bool) -> Void) {
		guard isOnline() else { return then(false) }
		inTurn { [self] in
			var ok = true
			if !changes.isEmpty {
				if let r = refs([id]), let old = ref(id) {
					let result = await send("tasks.edit", ["refs": r, "changes": changes.json], title: changes.text ?? title([id]), what: "Edit")
					if let result { follow([old], result) } else { ok = false }
				} else { gone(title([id])); ok = false }
				await store.refresh()
			}
			if ok, let spot {
				if let r = refs([id]), var p = params(spot) {
					p["refs"] = r
					ok = await send("tasks.move", .object(p), title: title([id]), what: "Move") != nil
				} else { gone(title([id])); ok = false }
				await store.refresh()
			}
			then(ok)
		}
	}

	/// Adds a task and calls back with it once it is in the lists, or with nil.
	public func add(_ text: String, at spot: Spot, then: @escaping (TaskID?) -> Void) {
		guard isOnline() else { return then(nil) }
		inTurn { [self] in
			guard var p = params(spot) else { gone(text); return then(nil) }
			p["fields"] = ["text": .string(text)]
			guard let result = await send("tasks.add", .object(p), title: text, what: "Add task", keep: true), let now = try? result["task"]?["ref"]?.decode(TaskRef.self) else { return then(nil) }
			await store.refresh()
			then(store.tracker.id(now.key))
		}
	}

	/// Any other change: projects, favorites, perspectives. Calls back with what Purist returned. `refused` returns true if it has dealt with a refusal itself.
	public func change(_ method: String, _ params: JSONValue, title: String, what: String, undoable: Bool = true, keep: Bool = false, refused: ((PuristError) -> Bool)? = nil, then: @escaping (JSONValue?) -> Void = { _ in }) {
		guard isOnline() else { return then(nil) }
		inTurn { [self] in
			let result = await send(method, params, title: title, what: what, undoable: undoable, keep: keep, refused: refused)
			await store.refresh()
			then(result)
		}
	}

	// MARK: Undo

	public func undo() {
		guard isOnline() else { return }
		asked = [:]
		inTurn { [self] in
			guard let step = undoSteps.popLast() else { return }
			switch await outbox.perform(OutboxItem(method: "changes.undo", params: ["id": .string(step.changeID)], title: "Undo \(step.label)", detail: "Undo", waits: false)) {
			case .success(let answer):
				store.reopen(step.closed)
				if let said = answer.json["message"]?.string, !said.isEmpty { onMessage(said) }
			case .failure(let why):
				// Purist drops a step it can't undo, unless it never got there.
				if case .notSent = why { undoSteps.append(step) }
				onProblem("“\(step.label)” was not undone", why.localizedDescription)
			}
			store.didWrite()
		}
	}
}
