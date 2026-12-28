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
	public let bridge: Bridge
	private let cache: SnapshotCache
	private var watcher: VaultWatcher?
	private var observers: [UUID: (Change) -> Void] = [:]
	private var reading: Task<Void, Never>?
	private var readAgain = false
	private var known: [String: String] = [:]

	public struct Change: Sendable {
		/// False when only the time or the connection changed, so there is nothing to redraw.
		public var snapshot: Bool
	}

	public init(bridge: Bridge, cache: SnapshotCache) {
		self.bridge = bridge
		self.cache = cache
		if let saved = cache.load(vault: bridge.instance.vault) {
			snapshot = saved.snapshot
			readAt = saved.readAt
			tracker.update(to: saved.snapshot.tasks)
		}
	}

	/// The lists were worked out on another day, so "Today" and the rest are wrong.
	public func isOutOfDate(today: String = Day.today()) -> Bool { snapshot.map { $0.today != today } ?? false }

	public func watchVault() {
		watcher = VaultWatcher(vault: bridge.instance.vault) { [weak self] in
			Task { @MainActor in self?.refreshSoon() }
		}
	}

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
		let outcome = await bridge.read("snapshot")
		switch outcome {
		case .finished(let result):
			let decoded = await Task.detached { Result { try result.decode(Snapshot.self) } }.value
			guard case .success(let new) = decoded else {
				setReach(.problem("This version of Purist does not have what the app needs. Update the plugin."))
				return
			}
			let changed = new != snapshot
			let now = Date()
			if changed {
				tracker.update(to: new.tasks, known: known)
				snapshot = new
			}
			known = [:]
			// Saved now and then even when nothing changed, so the time it shows is about right.
			if changed || readAt.map({ now.timeIntervalSince($0) > 25 }) ?? true {
				let saved = SnapshotCache.Saved(readAt: now, vault: bridge.instance.vault, snapshot: new)
				let cache = cache
				Task.detached(priority: .utility) { try? cache.save(saved) }
			}
			readAt = now
			reach = .ok
			tell(Change(snapshot: changed))
		case .rejected(let error): setReach(.problem(error.message))
		case .neverRan(let why), .unknown(let why): setReach(.problem(why))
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

	public func setReach(_ new: Reach) {
		guard new != reach else { return }
		reach = new
		tell(Change(snapshot: false))
	}
}
