import Network
import PuristCore
import SwiftUI

/// What every screen shares.
@MainActor @Observable
final class AppModel {
	static let shared = AppModel()

	@ObservationIgnored let preferences = Preferences()
	@ObservationIgnored let client = Shared.client()
	@ObservationIgnored let store: Store
	@ObservationIgnored let outbox: Outbox
	@ObservationIgnored let journal: Journal
	@ObservationIgnored let actions: Actions
	@ObservationIgnored let projects: Projects
	@ObservationIgnored let lists: Lists
	@ObservationIgnored let drafts: DraftFile
	let navigator = Navigator()

	// Copies of what the store and queue hold, so the screens follow them.
	private(set) var snapshot: Snapshot?
	private(set) var notice: String?
	/// Why nothing but adding and completing can be done now, or nil.
	private(set) var offline: String?
	private(set) var attention: [OutboxItem] = []
	private(set) var waiting: [OutboxItem] = []
	private(set) var waitingReason = ""
	private(set) var status: ServerStatus?
	private(set) var canUndo = false
	private(set) var isSetUp = false
	/// Goes up with every change, for what is read straight from the store.
	private(set) var revision = 0

	struct Toast: Equatable { var id = UUID(); var text: String; var undo = false }
	private(set) var toast: Toast?

	@ObservationIgnored private var showing: [ObjectIdentifier: ListModel] = [:]
	@ObservationIgnored private var hidingToast: Task<Void, Never>?
	@ObservationIgnored private var ticking: Task<Void, Never>?
	@ObservationIgnored private let network = NWPathMonitor()
	@ObservationIgnored private var hadNetwork = true

	private init() {
		let folder = URL.applicationSupportDirectory.appendingPathComponent("Purist")
		store = Store(bridge: client, cache: SnapshotCache(file: folder.appendingPathComponent("snapshot.json")))
		outbox = Outbox(bridge: client, file: folder.appendingPathComponent("outbox.json"))
		journal = Journal(file: folder.appendingPathComponent("typing.json"))
		drafts = DraftFile(folder: folder)
		actions = Actions(store: store, outbox: outbox)
		projects = Projects(actions: actions, store: store)
		lists = Lists(actions: actions, store: store)
		outbox.ready = { [weak self] in await self?.notReady() }
		outbox.onChange = { [weak self] in self?.copyQueue() }
		outbox.onAttention = { [weak self] in self?.actions.queueStuck($0) }
		outbox.onFinished = { [weak self] in self?.actions.queueFinished($0, $1) }
		actions.onProblem = { Alerts.show($0, $1) }
		actions.onMessage = { [weak self] in self?.show(Toast(text: $0)) }
		actions.onTouched = { [weak self] ids in self?.showing.values.forEach { $0.touch(ids) } }
		actions.onSteps = { [weak self] new in
			guard let self else { return }
			canUndo = !actions.undoSteps.isEmpty
			if let new { show(Toast(text: new.label, undo: true)) } else if toast?.undo == true { toast = nil }
		}
		projects.onDependents = { titles, answer in Alerts.ask(.dependents(titles), cancelled: { answer(false) }) { answer(true) } }
		projects.onRenamed = { [weak self] old, new in self?.renamed(old, new) }
		_ = store.observe { [weak self] in self?.copyStore($0) }

		isSetUp = client.access != nil
		journal.adopt(into: outbox)
		actions.showQueued()
		copyStore(.init(snapshot: true))
		copyQueue()
		network.pathUpdateHandler = { [weak self] path in
			let has = path.status == .satisfied
			Task { @MainActor in
				guard let self, has != self.hadNetwork else { return }
				self.hadNetwork = has
				if has { self.wake() }
			}
		}
		network.start(queue: .main)
	}

	private func copyStore(_ change: Store.Change) {
		let old = snapshot
		if change.snapshot, snapshot != store.snapshot { snapshot = store.snapshot }
		if old != nil, let old, let now = snapshot, old.projects != now.projects { preferences.follow(old, now) }
		copyReach()
		revision += 1
	}
	private func copyReach() {
		func set<T: Equatable>(_ path: ReferenceWritableKeyPath<AppModel, T>, _ value: T) { if self[keyPath: path] != value { self[keyPath: path] = value } }
		set(\.notice, store.notice ?? (actions.blocked.map { "\($0) New tasks and completions wait on this device." }))
		set(\.offline, isSetUp ? actions.offline : HTTPClient.noServer)
	}
	private func copyQueue() {
		attention = outbox.attention
		waiting = outbox.waiting
		waitingReason = outbox.lastReason
	}

	// MARK: Coming and going

	/// The app has come to the front, or the network is back.
	func wake() {
		adoptShared()
		outbox.run()
		refreshSoon()
		ticking?.cancel()
		ticking = Task { [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(for: .seconds(30))
				guard !Task.isCancelled else { return }
				await self?.refresh()
			}
		}
	}
	/// Finishes sending what is waiting, for as long as the system allows.
	func sleep() {
		ticking?.cancel()
		ticking = nil
		guard !outbox.waiting.isEmpty else { return }
		// UIKit: SwiftUI has nothing that keeps the app running for a moment after it is left.
		var id = UIBackgroundTaskIdentifier.invalid
		func end() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
		id = UIApplication.shared.beginBackgroundTask { end() }
		outbox.run()
		Task {
			await outbox.settledForNow()
			end()
		}
	}
	func refreshSoon() { Task { await refresh() } }
	func refresh() async {
		guard isSetUp else { return }
		async let lists: Void = store.refresh()
		await readStatus()
		await lists
		copyReach()
	}
	private func readStatus() async {
		guard let access = client.access else { return }
		guard case .success(let now) = await client.status(of: access), access == client.access else { return }
		if status != now { status = now }
		let wasBlocked = actions.blocked != nil
		actions.blocked = now.writesEnabled ? nil : "Changes are turned off on the server."
		if wasBlocked, actions.blocked == nil { outbox.run() }
		copyReach()
	}
	/// Asked before anything is sent. The server itself refuses what it can't do, so only what is known here is checked.
	private func notReady() async -> String? {
		guard client.access != nil else { return HTTPClient.noServer }
		if actions.blocked != nil { await readStatus() }
		return actions.blocked
	}
	private func adoptShared() {
		guard let box = Shared.box else { return }
		let unreadable = box.adopt(into: outbox)
		if !unreadable.isEmpty { Alerts.show("Something shared could not be read", "It was kept, but could not be added. Share it again if you still have it.") }
	}

	/// Starts using a server. What is waiting stays, and is sent there.
	func use(_ access: ServerAccess) throws {
		let moved = access.address != client.access?.address
		try Shared.save(access)
		client.access = access
		if moved { store.forgetLists(); status = nil }
		isSetUp = true
		actions.blocked = nil
		store.setReach(.checking)
		copyReach()
		wake()
	}

	// MARK: Lists on screen

	func add(_ list: ListModel) { showing[ObjectIdentifier(list)] = list }
	func remove(_ list: ListModel) { showing[ObjectIdentifier(list)] = nil }
	private func renamed(_ old: String, _ new: String) {
		preferences.renamed(old, new)
		navigator.renamed(old, new)
	}

	// MARK: Saying things

	func show(_ new: Toast) {
		toast = new
		UIAccessibility.post(notification: .announcement, argument: new.text)
		hidingToast?.cancel()
		hidingToast = Task { [weak self] in
			// Longer for VoiceOver, which has to get to the button first.
			try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 20 : 6))
			if !Task.isCancelled { self?.toast = nil }
		}
	}
	func undo() {
		guard canUndo else { return Alerts.show("There is nothing to undo", "Changes made here since the app was opened can be undone. Favorites, perspectives and settings can’t be.") }
		toast = nil
		actions.undo()
	}

	// MARK: Asking first

	func complete(_ ids: [TaskID]) {
		let open = ids.filter { store.closed[$0] == nil }
		if open.isEmpty { return actions.reopen(ids) }
		Alerts.ask(actions.questionBeforeClosing(open, "Complete")) { [actions] in actions.complete(open) }
	}
	func cancel(_ ids: [TaskID]) { Alerts.ask(actions.questionBeforeClosing(ids, "Cancel")) { [actions] in actions.cancel(ids) } }
	func delete(_ ids: [TaskID]) { Alerts.ask(actions.questionBeforeDeleting(ids)) { [actions] in actions.delete(ids) } }
	func toggleFlag(_ ids: [TaskID]) {
		let all = ids.compactMap(actions.task).allSatisfy { $0.priority == .high }
		actions.edit(ids, TaskChanges(priority: all ? Priority.none : .high))
	}

	// MARK: Opening

	/// Goes to the list a task is in and shows it there.
	func reveal(_ id: TaskID) {
		guard let task = actions.task(id) else { return }
		guard let route = snapshot?.route(ofNote: task.ref.path) else { return openInObsidian(task.ref.path) }
		navigator.reveal = id
		navigator.go(route)
	}
	/// A note, or anything else a link can name. Obsidian on the phone finds it by name in the vault there.
	func openInObsidian(_ file: String) {
		var c = URLComponents()
		c.scheme = "obsidian"
		c.host = "open"
		var items = [URLQueryItem(name: "file", value: file)]
		if let vault = preferences.vaultName ?? status?.vault.name { items.insert(URLQueryItem(name: "vault", value: vault), at: 0) }
		c.queryItems = items
		// Obsidian reads + as itself, so spaces must be %20, which is what URLComponents writes.
		guard let url = c.url else { return }
		UIApplication.shared.open(url) { if !$0 { Alerts.show("That could not be opened in Obsidian", "Is Obsidian installed on this device?") } }
	}
	/// A link in a task: a project here, another note in Obsidian, or an address in the browser.
	func open(_ part: TextPart, from note: String) {
		guard let target = part.target else { return }
		if part.kind == .url {
			guard let url = URL(string: target) else { return Alerts.show("That link could not be opened", target) }
			UIApplication.shared.open(url) { if !$0 { Alerts.show("That link could not be opened", target) } }
			return
		}
		let name = Snapshot.note(target)
		if !name.isEmpty, let project = snapshot?.project(linkedTo: target) { return navigator.go(.project(project.path)) }
		openInObsidian(name.isEmpty ? note : target)
	}
}
