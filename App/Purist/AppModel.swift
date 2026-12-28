import AppKit
import PuristCore

/// What every window shares.
@MainActor
final class AppModel {
	static let shared = AppModel()

	let preferences = Preferences()
	let bridge: Bridge
	let store: Store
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
	}

	func start() {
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

	func openInObsidian(_ path: String, line: Int? = nil) {
		Task {
			let params: JSONValue = ["path": .string(path), "line": line.map { .number(Double($0)) } ?? .null]
			switch await bridge.read("ui.open", params) {
			case .finished: break
			case .rejected(let e): Alerts.show("That could not be opened in Obsidian.", e.message)
			case .neverRan(let why), .unknown(let why): Alerts.show("That could not be opened in Obsidian.", why)
			}
		}
	}

	/// Opens a link from a task: a note in Obsidian, or a web address in the browser.
	func open(_ part: TextPart) {
		guard let target = part.target else { return }
		if part.kind == .url {
			if let url = URL(string: target) { NSWorkspace.shared.open(url) }
			return
		}
		let name = target.split(separator: "#", omittingEmptySubsequences: false)[0].trimmingCharacters(in: .whitespaces)
		guard let snapshot = store.snapshot else { return }
		// A project is shown here. Purist resolves any other link itself.
		if let project = snapshot.projects.first(where: { $0.path == name || $0.path == "\(name).md" || $0.name == name }) {
			(NSApp.mainWindow?.windowController as? MainWindowController)?.go(.project(project.path))
			return
		}
		openInObsidian(name.hasSuffix(".md") ? name : "\(name).md")
	}
}

@MainActor
enum Alerts {
	static func show(_ title: String, _ text: String) {
		let alert = NSAlert()
		alert.messageText = title
		alert.informativeText = text
		present(alert) { _ in }
	}
	/// Asks a yes or no question. Return confirms and Esc cancels.
	static func confirm(_ title: String, _ text: String, button: String, destructive: Bool = false, then: @escaping () -> Void) {
		let alert = NSAlert()
		alert.messageText = title
		alert.informativeText = text
		alert.addButton(withTitle: button).hasDestructiveAction = destructive
		alert.addButton(withTitle: "Cancel")
		if destructive { alert.buttons[0].keyEquivalent = "\r" }
		present(alert) { if $0 == .alertFirstButtonReturn { then() } }
	}
	private static func present(_ alert: NSAlert, _ done: @escaping (NSApplication.ModalResponse) -> Void) {
		if let window = NSApp.keyWindow ?? NSApp.mainWindow { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
	}
}
