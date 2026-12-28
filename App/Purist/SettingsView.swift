import PuristCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
	@ObservedObject var preferences: Preferences
	private var model: AppModel { .shared }

	var body: some View {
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
				LabeledContent("Shortcut") { ShortcutField(preferences: preferences) }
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
		.frame(width: 560, height: 560)
	}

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
		if panel.runModal() == .OK { preferences.vault = panel.url?.path }
	}
}

/// Click, then press the keys. Esc keeps the old one and ⌫ clears it.
struct ShortcutField: View {
	@ObservedObject var preferences: Preferences
	@State private var monitor: Any?
	@State private var problem: String?

	var body: some View {
		VStack(alignment: .trailing) {
			Button(monitor != nil ? "Press the keys…" : preferences.quickAddShortcut?.label ?? "None") { monitor == nil ? listen() : stop() }
			if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
		}.onDisappear(perform: stop)
	}
	private func listen() {
		problem = nil
		// So the current one can be pressed without opening the panel.
		HotKeys.shared.set(1, nil) {}
		monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
			let new = Shortcut(event)
			if new.flags.isEmpty, event.keyCode == 53 { stop() }
			else if new.flags.isEmpty, event.keyCode == 51 { preferences.quickAddShortcut = nil; stop() }
			else if new.isGlobal {
				let old = preferences.quickAddShortcut
				preferences.quickAddShortcut = new
				stop()
				if let why = AppModel.shared.registerShortcuts() { preferences.quickAddShortcut = old; stop(); problem = why }
			} else { problem = "Use ⌘, ⌥ or ⌃ as well." }
			return nil
		}
	}
	private func stop() {
		if let monitor { NSEvent.removeMonitor(monitor) }
		monitor = nil
		AppModel.shared.registerShortcuts()
	}
}
