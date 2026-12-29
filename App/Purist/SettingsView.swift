import PuristCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
	@ObservedObject var preferences: Preferences
	@State private var canNotify = true
	private var model: AppModel { .shared }

	var body: some View {
		TabView {
			general.tabItem { Label("General", systemImage: "gearshape") }
			KeysView(preferences: preferences).tabItem { Label("Shortcuts", systemImage: "keyboard") }
		}
		.frame(width: 600, height: 580)
	}
	private var general: some View {
		Form {
			Section("Vault") {
				LabeledContent("Folder") {
					Text(model.bridge.blocked == nil ? model.bridge.instance.vault : preferences.vault ?? "None").textSelection(.enabled)
					if !AppConfig.isDev { Button("Choose…", action: chooseVault) }
				}
				LabeledContent("Connection", value: connection)
				Toggle("Allow changes to this vault", isOn: Binding(get: { preferences.allowChanges }, set: { preferences.allowChanges = $0; model.outbox.run() }))
			}
			Section("Quick add") {
				LabeledContent("Shortcut") { global(\.quickAddShortcut) }
				Toggle("Offer someday projects", isOn: Binding(get: { preferences.offerSomeday }, set: { preferences.offerSomeday = $0 }))
				LabeledContent("Lists") {
					VStack(alignment: .trailing) {
						ForEach(preferences.listNotes, id: \.self) { path in
							HStack {
								Text(path)
								Button("Remove") { preferences.listNotes.removeAll { $0 == path } }
							}
						}
						Button("Add…", action: chooseLists)
					}
				}
			}
			Section("New projects") {
				Picker("Status", selection: Binding(get: { preferences.newProjectStatus ?? model.store.snapshot?.settings.activeStatus ?? "" }, set: { preferences.newProjectStatus = $0 })) {
					ForEach(statuses, id: \.self) { Text($0).tag($0) }
				}
				Toggle("Sequential", isOn: Binding(get: { preferences.newProjectSequential }, set: { preferences.newProjectSequential = $0 }))
			}
			Section("App") {
				Toggle("Open at login", isOn: Binding(get: { LoginItem.isOn }, set: { LoginItem.set($0); preferences.objectWillChange.send() }))
				Toggle("Show in the menu bar", isOn: Binding(get: { preferences.menuBarItem }, set: { preferences.menuBarItem = $0; model.menuBar.refresh() }))
				LabeledContent("Open the main window") { global(\.windowShortcut) }
				if !canNotify {
					LabeledContent("Notifications are off, so changes that fail open a window instead") {
						Button("Turn On…") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")")!) }
					}
				}
			}
			if let s = model.store.snapshot?.settings {
				Section("From Purist (change these in Purist’s settings in Obsidian)") {
					LabeledContent("Projects folder", value: s.projectsFolder)
					LabeledContent("Inbox", value: s.inboxFile)
					LabeledContent("Headings", value: "\(s.actionsHeading), \(s.notesHeading)")
					LabeledContent("Properties", value: s.properties.values.sorted().joined(separator: ", "))
					LabeledContent("Statuses", value: ([s.activeStatus, s.onHoldStatus, s.ongoingStatus] + s.somedayStatuses).filter { !$0.isEmpty }.joined(separator: ", "))
				}
			}
		}
		.formStyle(.grouped)
		.task { canNotify = await Attention.canNotify() }
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { canNotify = await Attention.canNotify() } }
	}

	/// A shortcut that works in every app. The old one comes back if the new one can't be used.
	private func global(_ path: ReferenceWritableKeyPath<Preferences, Shortcut?>) -> some View {
		KeyRecorder(label: preferences[keyPath: path]?.label, listening: { $0 ? model.releaseShortcuts() : { _ = model.registerShortcuts() }() }) { new in
			if let new, !new.isGlobal { return "Use ⌘, ⌥ or ⌃ as well." }
			let old = preferences[keyPath: path]
			preferences[keyPath: path] = new
			if let why = model.registerShortcuts() { preferences[keyPath: path] = old; return why }
			return nil
		}
	}
	private var statuses: [String] { model.store.snapshot?.projectOptions.statuses ?? [] }

	private var connection: String {
		switch model.store.reach {
		case .checking: "Checking…"
		case .ok: "Connected"
		case .problem(let why): why
		}
	}
	private func chooseLists() {
		let root = model.bridge.instance.vault + "/", panel = NSOpenPanel()
		panel.allowsMultipleSelection = true
		panel.directoryURL = URL(fileURLWithPath: root)
		panel.allowedContentTypes = [.init(filenameExtension: "md")!]
		panel.message = "Choose notes from your vault that quick add can add lines to."
		guard panel.runModal() == .OK else { return }
		let paths = panel.urls.map { $0.resolvingSymlinksInPath().path }
		let inside = paths.filter { $0.hasPrefix(root) }.map { String($0.dropFirst(root.count)) }
		preferences.listNotes += inside.filter { !preferences.listNotes.contains($0) }
		if inside.count < paths.count { Alerts.show("Some of those were not added.", "Only notes in your vault can be lists.") }
	}
	private func chooseVault() {
		let panel = NSOpenPanel()
		panel.canChooseDirectories = true
		panel.canChooseFiles = false
		panel.message = "Choose the folder of your Obsidian vault."
		guard panel.runModal() == .OK, let path = panel.url?.path, path != preferences.vault else { return }
		do { _ = try Instance.real(vault: path) } catch { return Alerts.show("That can’t be used", error.localizedDescription) }
		preferences.vault = path
		Alerts.show("Quit and open Purist again", "It will use this vault from then on.")
	}
}

/// Click, then press the keys. Esc keeps the old one and ⌫ clears it.
struct KeyRecorder: View {
	var label: String?
	/// Before listening and after, so global shortcuts can be let go meanwhile.
	var listening: (Bool) -> Void = { _ in }
	/// Why the keys can't be used, or nil once they are set.
	var set: (Shortcut?) -> String?
	@State private var monitor: Any?
	@State private var problem: String?

	var body: some View {
		VStack(alignment: .trailing) {
			Button(monitor != nil ? "Press the keys…" : label ?? "None") { monitor == nil ? listen() : stop() }
			if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
		}.onDisappear(perform: stop)
	}
	private func listen() {
		problem = nil
		listening(true)
		monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
			let new = Shortcut(event)
			if new.flags.isEmpty, event.keyCode == 53 { stop(); return nil }
			let why = set(new.flags.isEmpty && event.keyCode == 51 ? nil : new)
			stop()
			problem = why
			return nil
		}
	}
	private func stop() {
		guard let monitor else { return }
		NSEvent.removeMonitor(monitor)
		self.monitor = nil
		listening(false)
	}
}

/// The shortcuts of the main window, each with up to two keys.
struct KeysView: View {
	@ObservedObject var preferences: Preferences
	var body: some View {
		let conflicts = preferences.conflicts
		Form {
			if !conflicts.isEmpty {
				Section { ForEach(conflicts, id: \.titles) { c in
					Text("\(c.key.label) is used for \(c.titles.map { "“\($0)”" }.joined(separator: " and ")). Only the first works.").foregroundStyle(.red)
				} }
			}
			Section("Main window") { ForEach(Command.allCases, id: \.self) { row($0.title, $0.rawValue, preferences.shortcuts($0), $0.standard) } }
			Section {
				ForEach(ProcessAction.allCases, id: \.self) { row($0.title, "process.\($0.rawValue)", preferences.shortcuts($0), $0.standard) }
			} header: { Text("Process Inbox") } footer: {
				HStack {
					Text("↑ ↓ and ⇧↑ ⇧↓ always move and extend the selection. ⌫ while recording clears a key. Single keys act only when you are not typing.").foregroundStyle(.secondary)
					Spacer()
					Button("Restore All") { preferences.keys = [:] }.disabled(preferences.keys.isEmpty)
				}
			}
		}.formStyle(.grouped)
	}
	private func row(_ title: String, _ key: String, _ now: [Shortcut], _ standard: [Shortcut]) -> some View {
		LabeledContent(title) {
			HStack(alignment: .top) {
				ForEach(0..<max(1, min(2, now.count + 1)), id: \.self) { i in
					KeyRecorder(label: i < now.count ? now[i].label : "Add") { new in
						var all = now
						if let new { if i < all.count { all[i] = new } else { all.append(new) } } else if i < all.count { all.remove(at: i) }
						preferences.keys[key] = all == standard ? nil : all
						return nil
					}
				}
			}
		}
	}
}
