import PuristCore
import SwiftUI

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
				Toggle("Allow changes to this vault", isOn: Binding(get: { preferences.allowChanges }, set: { preferences.allowChanges = $0 }))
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
		.frame(width: 560, height: 460)
	}

	private var connection: String {
		switch model.store.reach {
		case .checking: "Checking…"
		case .ok: "Connected"
		case .problem(let why): why
		}
	}
	private func chooseVault() {
		let panel = NSOpenPanel()
		panel.canChooseDirectories = true
		panel.canChooseFiles = false
		panel.message = "Choose the folder of your Obsidian vault."
		if panel.runModal() == .OK { preferences.vault = panel.url?.path }
	}
}
