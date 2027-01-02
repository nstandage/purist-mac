import Foundation

/// The latest snapshot and whether Purist can be reached. The one source the windows read from.
@MainActor
public final class Store {
	public enum Reach: Hashable, Sendable {
		case checking
		case ok
		/// Why not, in words.
		case problem(String)
		public var problem: String? { if case .problem(let p) = self { return p }; return nil }
	}

	public private(set) var snapshot: Snapshot?
	public private(set) var readAt: Date?
	public private(set) var reach: Reach = .checking
	public private(set) var tracker = TaskTracker()
	public let bridge: Transport
	private let cache: SnapshotCache
	private var observers: [UUID: (Change) -> Void] = [:]
	private var reading: Task<Void, Never>?
	private var readAgain = false
	private var known: [String: String] = [:]

	public struct Change: Sendable {
		/// False when only the time or the connection changed, so there is nothing to redraw.
		public var snapshot: Bool
		public init(snapshot: Bool) { self.snapshot = snapshot }
	}

	public init(bridge: Transport, cache: SnapshotCache) {
		self.bridge = bridge
		self.cache = cache
		if let saved = cache.load(vault: bridge.source) {
			snapshot = saved.snapshot
			readAt = saved.readAt
			tracker.update(to: saved.snapshot.tasks)
		}
	}

	/// Tasks finished here, which lists keep showing until they are cleaned up.
	public private(set) var closed: [TaskID: ClosedRow] = [:]
	/// Goes up with every change that has been made, so a snapshot read before it is not shown.
	private var writes = 0
	private var writesRead = 0
	/// A change has been made that the snapshot does not show yet, so its lines may have moved.
	public var isStale: Bool { writes != writesRead }

	/// Marks tasks, and the open ones under them, as finished. Shown at once; `reopen` takes it back.
	public func close(_ ids: [TaskID], as standing: ListRow.Standing) {
		guard let snapshot else { return }
		func add(_ id: TaskID, root: TaskID) {
			guard closed[id] == nil, let key = tracker.key(id), let task = snapshot.tasks[key] else { return }
			let kids = task.kids.compactMap(tracker.id)
			closed[id] = ClosedRow(task: task, standing: standing, root: root, kids: kids)
			for k in kids { add(k, root: root) }
		}
		for id in ids { add(id, root: id) }
		tell(Change(snapshot: true))
	}
	/// Purist has made the change. `with` is what it wants back to reopen the task.
	public func didClose(_ id: TaskID, with closing: JSONValue?) {
		closed[id]?.closing = closing
		closed[id]?.isDone = true
		tracker.release(Set(closed.filter { $0.value.root == id }.keys))
	}
	/// It was refused, or has been undone. Tasks Purist had finished show as open at once, and are followed again from the next snapshot.
	public func reopen(_ ids: [TaskID]) {
		let roots = Set(ids)
		let back = closed.filter { roots.contains($0.value.root) }
		tracker.expectBack(back.filter { closed[$0.value.root]?.isDone == true }.mapValues(\.task))
		for (id, row) in back { if closed[row.root]?.isDone == true { closed[id]?.standing = .listed; reopening.insert(id) } }
		for id in back.keys where !reopening.contains(id) { closed[id] = nil }
		tell(Change(snapshot: true))
	}
	private var reopening: Set<TaskID> = []
	/// Call when a change has gone through.
	public func didWrite() { writes += 1; refreshSoon() }

	/// The lists were worked out on another day, so "Today" and the rest are wrong.
	public func isOutOfDate(today: String = Day.today()) -> Bool { snapshot.map { $0.today != today } ?? false }

	#if os(macOS)
	private var watcher: VaultWatcher?
	public func watchVault() {
		watcher = VaultWatcher(vault: bridge.source) { [weak self] in
			Task { @MainActor in self?.refreshSoon() }
		}
	}
	#endif

	public func observe(_ change: @escaping (Change) -> Void) -> UUID {
		let id = UUID()
		observers[id] = change
		return id
	}
	public func stopObserving(_ id: UUID) { observers[id] = nil }
	private func tell(_ change: Change) { for o in Array(observers.values) { o(change) } }

	/// Notes what a write said became of a task, so the next snapshot is matched up right.
	public func expect(_ old: String, became new: String) { known[old] = new }

	public func refreshSoon() { Task { await refresh() } }

	/// Reads a new snapshot. Calls made while one is being read share a single further read.
	public func refresh() async {
		if let reading {
			readAgain = true
			await reading.value
			return
		}
		let task = Task { @MainActor in
			repeat {
				readAgain = false
				await readOnce()
			} while readAgain
			reading = nil
		}
		reading = task
		await task.value
	}

	private func readOnce() async {
		let before = writes, source = bridge.source
		let outcome = await bridge.read("snapshot")
		switch outcome {
		case .finished(let result):
			// Another server was set up while this one was answering.
			guard source == bridge.source else { readAgain = true; return }
			let decoded = await Task.detached { Result { try result.decode(Snapshot.self) } }.value
			guard case .success(let new) = decoded else {
				setReach(.problem("This version of Purist does not have what the app needs. Update the plugin."))
				return
			}
			// Read before the latest change. Read again rather than show the old state for a moment.
			guard before == writes else { readAgain = true; return }
			writesRead = before
			let changed = new != snapshot || !tracker.isUpToDate(with: new.tasks)
			let now = Date()
			if changed {
				tracker.update(to: new.tasks, known: known)
				snapshot = new
			}
			known = [:]
			let reopened = !reopening.isEmpty
			for id in reopening { closed[id] = nil }
			reopening = []
			// Saved now and then even when nothing changed, so the time it shows is about right.
			if changed || readAt.map({ now.timeIntervalSince($0) > 25 }) ?? true {
				let saved = SnapshotCache.Saved(readAt: now, vault: source, snapshot: new)
				let cache = cache
				Task.detached(priority: .utility) { try? cache.save(saved) }
			}
			readAt = now
			reach = .ok
			tell(Change(snapshot: changed || reopened))
		case .rejected(let error): setReach(.problem(error.message))
		case .neverRan(let why), .unknown(let why), .pending(let why): setReach(.problem(why))
		}
	}

	/// Shows a change before Purist has confirmed it. The next read replaces it.
	public func showEarly(_ edit: (inout Snapshot) -> Void) {
		guard var s = snapshot else { return }
		edit(&s)
		guard s != snapshot else { return }
		snapshot = s
		tell(Change(snapshot: true))
	}

	/// Another server, whose lists these are not.
	public func forgetLists() {
		snapshot = nil
		readAt = nil
		closed = [:]
		reopening = []
		known = [:]
		reach = .checking
		tell(Change(snapshot: true))
	}

	public func setReach(_ new: Reach) {
		guard new != reach else { return }
		reach = new
		tell(Change(snapshot: false))
	}
}
