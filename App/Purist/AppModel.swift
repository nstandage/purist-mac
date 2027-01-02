import AppKit
import PuristCore

/// What every window shares.
@MainActor
final class AppModel {
	static let shared = AppModel()

	let preferences = Preferences()
	let bridge: Bridge
	let store: Store
	let outbox: Outbox
	let attention = Attention()
	let journal: Journal
	let actions: Actions
	let projects: Projects
	let lists: Lists
	let menuBar = MenuBar()
	lazy var processInbox = ProcessInbox()
	private(set) var panel: QuickAddPanel!
	private var lastLaunch = Date.distantPast
	private var timer: Timer?

	private init() {
		let device = Host.current().localizedName ?? "Mac"
		let spool: Spool
		do { spool = try Spool(folder: AppConfig.folder.appendingPathComponent("spool")) } catch {
			fatalError("The app's own folder can't be used: \(error.localizedDescription)")
		}
		switch AppConfig.instance(vault: preferences.vault) {
		case .success(let instance): bridge = Bridge(instance: instance, spool: spool, device: device)
		case .failure(let why): bridge = Bridge(instance: .nowhere, spool: spool, device: device, blocked: why.message)
		}
		store = Store(bridge: bridge, cache: SnapshotCache(file: AppConfig.folder.appendingPathComponent("snapshot.json")))
		outbox = Outbox(bridge: bridge, file: AppConfig.folder.appendingPathComponent("outbox.json"))
		journal = Journal(file: AppConfig.folder.appendingPathComponent("typing.json"))
		actions = Actions(store: store, outbox: outbox)
		projects = Projects(actions: actions, store: store)
		lists = Lists(actions: actions, store: store)
		outbox.allowed = { [preferences] in preferences.allowChanges }
		outbox.ready = { [weak self] in await self?.readyToSend() }
		outbox.onChange = { [weak self] in self?.attention.refresh() }
		outbox.onAttention = { [weak self] in self?.actions.queueStuck($0); self?.attention.notify($0) }
		outbox.onFinished = { [weak self] in self?.actions.queueFinished($0, $1) }
		actions.onProblem = { Alerts.show($0, $1) }
		actions.onMessage = { [weak self] text in self?.window?.flash(text) }
		actions.onTouched = { [weak self] ids in self?.windows.forEach { $0.touch(ids) } }
		projects.onDependents = { titles, answer in
			Alerts.confirm("Other tasks depend on this one", "\(titles.map { "“\($0)”" }.joined(separator: ", ")) \(titles.count == 1 ? "is" : "are") waiting for it. Turning it into a project removes its line, so that link will point at nothing.", button: "Continue", cancelled: { answer(false) }) { answer(true) }
		}
		projects.onRenamed = { [weak self] old, new in self?.windows.forEach { $0.renamed(old, new) } }
	}

	var windows: [MainWindowController] { (NSApp.delegate as? AppDelegate)?.windows ?? [] }
	/// The window in front.
	var window: MainWindowController? { NSApp.mainWindow?.windowController as? MainWindowController ?? windows.last }

	/// Asks Purist whether it can take changes now. Returns why not, or nil.
	func problem() async -> String? {
		switch await bridge.read("status") {
		case .finished(let answer):
			guard let s = try? answer.decode(PuristStatus.self), s.purist.methods?.contains("tasks.add") == true else { return "The Purist plugin is too old for this app." }
			if !s.tasks.ok { return s.tasks.problem ?? "The Tasks plugin is not working." }
			return s.indexing ? "Obsidian is still reading your notes." : nil
		case .rejected(let e): return e.message
		case .neverRan(let why), .unknown(let why), .pending(let why): return why
		}
	}

	/// Checked before each waiting change. Starts Obsidian for changes that may wait, but not more than once a minute.
	private func readyToSend() async -> String? {
		let why = await problem()
		if why == Bridge.notRunning, bridge.blocked == nil, outbox.waiting.contains(where: \.waits), Date().timeIntervalSince(lastLaunch) > 60 {
			lastLaunch = Date()
			if let cannot = Launcher.start(bridge.instance) { return "\(Bridge.notRunning) \(cannot)" }
		}
		return why
	}

	/// Makes the panel ahead of time, so the shortcut only has to show it.
	func preparePanel() {
		panel = QuickAddPanel(file: DraftFile(folder: AppConfig.folder), alreadySent: Set(outbox.items.map(\.id)))
		journal.adopt(into: outbox)
		actions.showQueued()
		attention.refresh()
	}
	/// Why the quick-add shortcut can't be used, or nil.
	@discardableResult
	func registerShortcuts() -> String? {
		let first = HotKeys.shared.set(1, preferences.quickAddShortcut) { [weak self] in self?.panel.open() }
		return first ?? HotKeys.shared.set(2, preferences.windowShortcut) { (NSApp.delegate as? AppDelegate)?.bringForward() }
	}
	func releaseShortcuts() { for id in [1, 2] as [UInt32] { HotKeys.shared.set(id, nil) {} } }

	func start() {
		preparePanel()
		attention.start()
		if let why = registerShortcuts() { DispatchQueue.main.async { self.window?.flash("A shortcut could not be set. \(why)") } }
		menuBar.refresh()
		// In another keyboard layout the same letter is on another key.
		DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"), object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { _ = AppModel.shared.registerShortcuts() }
		}
		// Settles what was being sent when the app last quit, then sends the rest.
		outbox.run()
		store.refreshSoon()
		guard bridge.blocked == nil else { return }
		store.watchVault()
		timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
			MainActor.assumeIsolated {
				// Only while someone can see it.
				if NSApp.windows.contains(where: { $0.isVisible && $0.occlusionState.contains(.visible) }) { AppModel.shared.store.refreshSoon() }
			}
		}
	}

	/// Tests are told what would be opened, and nothing is.
	var opened: ((String) -> Void)?

	func openInObsidian(_ path: String, line: Int? = nil) {
		if let opened { return opened(path) }
		Task {
			let params: JSONValue = ["path": .string(path), "line": line.map { .number(Double($0)) } ?? .null]
			switch await bridge.read("ui.open", params) {
			case .finished: break
			case .rejected(let e): Alerts.show("That could not be opened in Obsidian.", e.message)
			case .neverRan(let why), .unknown(let why), .pending(let why): Alerts.show("That could not be opened in Obsidian.", why)
			}
		}
	}

	/// Opens a link from a task: a project here, another note in Obsidian, or an address in the browser.
	/// - Parameter source: the note the link is in.
	func open(_ part: TextPart, from source: String) {
		guard let target = part.target else { return }
		if part.kind == .url {
			guard let url = URL(string: target) else { return Alerts.show("That link could not be opened.", target) }
			if let opened { return opened(target) }
			if !NSWorkspace.shared.open(url) { Alerts.show("That link could not be opened.", target) }
			return
		}
		if !Snapshot.note(target).isEmpty, let project = store.snapshot?.project(linkedTo: target) {
			window?.go(.project(project.path))
			return
		}
		let vault = bridge.instance.vault
		Task {
			let (empty, path) = await Task.detached {
				let files = NoteFinder.files(in: vault)
				return (files.isEmpty, NoteFinder.find(target, from: source, among: files))
			}.value
			if empty { return Alerts.show("Your vault could not be read.", "Allow Purist to use its folder in System Settings, Privacy & Security, Files and Folders.") }
			guard let path else { return Alerts.show("That note could not be found.", "There is no “\(Snapshot.note(target))” in the vault.") }
			openInObsidian(path)
		}
	}
}

@MainActor
enum Alerts {
	/// Tests answer here instead of a person.
	static var answer: ((String, String) -> Bool)?
	static func show(_ title: String, _ text: String) {
		if let answer { _ = answer(title, text); return }
		let alert = NSAlert()
		alert.messageText = title
		alert.informativeText = text
		present(alert) { _ in }
	}
	/// Asks a yes or no question. Return confirms and Esc cancels.
	static func confirm(_ title: String, _ text: String, button: String, destructive: Bool = false, cancelled: @escaping () -> Void = {}, then: @escaping () -> Void) {
		if let answer { answer(title, text) ? then() : cancelled(); return }
		let alert = NSAlert()
		alert.messageText = title
		alert.informativeText = text
		alert.addButton(withTitle: button).hasDestructiveAction = destructive
		alert.addButton(withTitle: "Cancel")
		if destructive { alert.buttons[0].keyEquivalent = "\r" }
		present(alert) { $0 == .alertFirstButtonReturn ? then() : cancelled() }
	}
	private static func present(_ alert: NSAlert, _ done: @escaping (NSApplication.ModalResponse) -> Void) {
		if let window = NSApp.keyWindow ?? NSApp.mainWindow { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
	}
}
