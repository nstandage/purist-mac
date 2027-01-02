import PuristCore
import SwiftUI

/// What did not go through, and what is waiting to be sent.
struct AttentionView: View {
	@Environment(AppModel.self) private var model
	@Environment(\.dismiss) private var dismiss
	let isSheet: Bool
	@State private var checking: OutboxItem?
	@State private var discarding: OutboxItem?
	@State private var problem: String?

	var body: some View {
		List {
			if let problem { Text(problem).foregroundStyle(.red) }
			ForEach(model.attention) { item in
				Section {
					row(item)
					Text(item.reason ?? "").foregroundStyle(.red)
					if item.isUnknown { Text("It may already be in your notes. Check before trying again.").foregroundStyle(.secondary) }
					if let now = current(item) {
						VStack(alignment: .leading, spacing: 2) { Text("The task now").font(.footnote).foregroundStyle(.secondary); Text(now) }
					}
					HStack {
						Button("Try Again") { if item.isUnknown { checking = item } else { attempt { try model.outbox.sendAgain(item.id) } } }.accessibilityIdentifier("tryAgain")
						Spacer()
						Button("Copy") { UIPasteboard.general.string = "\(item.title)\n\(item.detail)" }
						Spacer()
						Button("Discard", role: .destructive) { discarding = item }.accessibilityIdentifier("discard")
					}.buttonStyle(.borderless)
				}
			}
			if !model.waiting.isEmpty {
				Section { ForEach(model.waiting) { row($0) } } header: { Text("Waiting to be sent") } footer: { Text(model.waitingReason) }
			}
		}
		.overlay { if model.attention.isEmpty, model.waiting.isEmpty { ContentUnavailableView("Nothing needs attention", systemImage: "checkmark.seal") } }
		.navigationTitle("Needs Attention").navigationBarTitleDisplayMode(.inline)
		.toolbar {
			if isSheet { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
			if !model.waiting.isEmpty { ToolbarItem(placement: .primaryAction) { Button("Send Now", systemImage: "arrow.clockwise") { model.outbox.run() } } }
		}
		.confirmationDialog("Did you check that it isn’t already there?", isPresented: Binding { checking != nil } set: { if !$0 { checking = nil } }, titleVisibility: .visible, presenting: checking) { item in
			Button("Try Again") { attempt { try model.outbox.sendAgain(item.id) } }
		} message: { Text("“\($0.title)” may have been saved the first time. Trying again could add it twice.") }
		.confirmationDialog("Discard this change?", isPresented: Binding { discarding != nil } set: { if !$0 { discarding = nil } }, titleVisibility: .visible, presenting: discarding) { item in
			Button("Discard", role: .destructive) { attempt { try model.outbox.dismiss(item.id) } }
		} message: { Text("“\($0.title)” will not be sent, and its text will be gone.") }
	}
	private func attempt(_ work: () throws -> Void) { do { try work(); problem = nil } catch { problem = "That could not be saved. \(error.localizedDescription)" } }
	private func row(_ item: OutboxItem) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(item.title).fontWeight(.medium)
			if !item.detail.isEmpty { Text(item.detail).font(.callout).foregroundStyle(.secondary) }
		}.textSelection(.enabled)
	}
	/// What is on the line the change was for, if the change was for a task.
	private func current(_ item: OutboxItem) -> String? {
		guard let s = model.snapshot else { return nil }
		let refs = (item.params["refs"]?.array ?? item.params["ref"].map { [$0] } ?? []).compactMap { try? $0.decode(TaskRef.self) }
		guard !refs.isEmpty else { return nil }
		return refs.map { ref in
			if let t = s.tasks[ref.key], t.ref.raw == ref.raw { return "\(t.text) (not changed)" }
			if let t = s.tasks.values.first(where: { $0.ref.path == ref.path && $0.ref.raw == ref.raw }) { return "\(t.text) (not changed)" }
			return s.tasks[ref.key].map { "\($0.text) (on the same line)" } ?? "No longer open in \(s.placeName(ref.path))"
		}.joined(separator: "\n")
	}
}

struct SettingsView: View {
	@Environment(AppModel.self) private var model
	@Environment(Preferences.self) private var preferences
	@Environment(\.dismiss) private var dismiss
	let isSheet: Bool

	var body: some View {
		@Bindable var preferences = preferences
		List {
			ServerSection()
			if !model.navigator.isWide {
				Section { NavigationLink { TabBarSettings() } label: { Label("Tab Bar", systemImage: "rectangle.split.3x1") }.accessibilityIdentifier("tabBarSettings") }
			}
			Section("Quick add") {
				NavigationLink { ListNotesSettings() } label: { HStack { Label("List Notes", systemImage: "list.bullet.rectangle"); Spacer(); Text("\(preferences.listNotes.count)").foregroundStyle(.secondary) } }.accessibilityIdentifier("listNotes")
				Toggle("Offer someday projects", isOn: $preferences.offerSomeday)
			}
			Section("New projects") {
				let active = model.snapshot?.settings.activeStatus ?? "active"
				Picker("Status", selection: Binding { preferences.newProjectStatus ?? active } set: { preferences.newProjectStatus = $0 == active ? nil : $0 }) { ForEach(model.snapshot?.projectOptions.statuses ?? [active], id: \.self) { Text($0).tag($0) } }
				Toggle("Sequential", isOn: $preferences.newProjectSequential)
			}
			Section {
				Toggle("Show tasks in Upcoming on the day they start", isOn: Binding { model.snapshot?.settings.showOnStartDay == true } set: { model.lists.setShowOnStartDay($0) }).disabled(model.offline != nil)
			} header: { Text("Upcoming") } footer: { Text("This is Purist’s own setting, so it changes everywhere.") }
			Section {
				TextField(model.status?.vault.name ?? "Vault name", text: Binding { preferences.vaultName ?? "" } set: { preferences.vaultName = $0.isEmpty ? nil : $0 }).autocorrectionDisabled().textInputAutocapitalization(.never)
			} header: { Text("Vault in Obsidian on this device") } footer: { Text("Only needed if the vault has another name here than on the Mac. It is used to open notes in Obsidian.") }
			Section {
				LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
				if let s = model.status {
					LabeledContent("Server", value: s.server.version)
					if let p = s.purist { LabeledContent("Purist plugin", value: p.purist.version) }
				}
			} footer: {
				if Shared.folder == nil { Text("Sharing from other apps will not work: this copy was signed without the App Group it needs.").foregroundStyle(.orange) }
			}
		}
		.navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
		.toolbar { if isSheet { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("done") } } }
	}
}

private struct ServerSection: View {
	@Environment(AppModel.self) private var model
	@State private var address = ""
	@State private var token = ""
	@State private var testing = false
	@State private var result: (ok: Bool, text: String)?
	var body: some View {
		Section {
			TextField("https://name.tailnet.ts.net", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("serverAddress")
			SecureField(model.isSetUp ? "Token (saved)" : "Token", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("serverToken")
			Button { test() } label: { HStack { Text(changed ? "Save and Test Connection" : "Test Connection"); if testing { Spacer(); ProgressView() } } }.disabled(testing).accessibilityIdentifier("testConnection")
			if let result { Label(result.text, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(result.ok ? .green : .red).accessibilityIdentifier("testResult") }
			NavigationLink("Keeping Tailscale On") { TailscaleHelp() }
		} header: { Text("Server") } footer: { Text("The token is kept in this device’s Keychain.") }
		.onAppear { if address.isEmpty { address = model.client.access?.address.absoluteString ?? "" } }
	}
	private var changed: Bool { !token.isEmpty || address != model.client.access?.address.absoluteString ?? "" }
	private func test() {
		let typed = token.trimmingCharacters(in: .whitespacesAndNewlines)
		guard case .success(let url) = ServerAccess.address(address, insecure: Shared.isDev) else {
			if case .failure(let p) = ServerAccess.address(address, insecure: Shared.isDev) { result = (false, p.localizedDescription) }
			return
		}
		// A saved token only ever goes to the address it was typed for.
		if typed.isEmpty, let now = model.client.access, now.address != url { result = (false, "Type the token for the new address."); return }
		guard let secret = typed.isEmpty ? model.client.access?.token : typed else { result = (false, "Type the token. It is made on the Mac mini, with “purist-server token create”."); return }
		let access = ServerAccess(address: url, token: secret)
		testing = true
		result = nil
		Task {
			let answer = await model.client.status(of: access)
			testing = false
			switch answer {
			case .success(let s):
				do { if access != model.client.access { try model.use(access) } } catch { result = (false, error.localizedDescription); return }
				token = ""
				address = url.absoluteString
				if let why = s.problem { result = (false, why) } else { result = (true, "Connected to “\(s.vault.name)”." + (s.writesEnabled ? "" : " Changes are turned off on the server, so this app can only read for now.")) }
				model.refreshSoon()
			case .failure(let e):
				result = (false, e.code == "unauthorized" ? "The server answered, but it does not accept this token." : e.message + (access != model.client.access && changed ? " Nothing was saved." : ""))
			}
		}
	}
}

private struct TailscaleHelp: View {
	var body: some View {
		List {
			Section { Text("Purist reaches the server through Tailscale. iOS can turn Tailscale on by itself whenever Purist needs it.") }
			Section("Turn on VPN On Demand") {
				Text("1. Open the Tailscale app and sign in.")
				Text("2. Tap your profile picture, then VPN On Demand. If it is missing, update Tailscale.")
				Text("3. Turn it on, and choose Always for Wi-Fi and for Cellular.")
			}
			Section { Text("iOS allows one VPN app at a time to do this. Connecting another VPN turns it off until you connect Tailscale again.").foregroundStyle(.secondary) }
			Section { Text("If lists stop updating, check that VPN shows as connected in Settings, General, VPN & Device Management.").foregroundStyle(.secondary) }
		}.navigationTitle("Tailscale").navigationBarTitleDisplayMode(.inline)
	}
}

struct TabBarSettings: View {
	@Environment(AppModel.self) private var model
	@Environment(Preferences.self) private var preferences
	@State private var adding = false
	var body: some View {
		List {
			Section {
				Label("Home", systemImage: "house").foregroundStyle(.secondary)
				ForEach(preferences.slots) { slot in
					let place = model.snapshot?.place(slot.route)
					HStack {
						Label(place?.name ?? slot.name, systemImage: place?.symbol ?? "questionmark.circle")
						if place == nil, model.snapshot != nil { Spacer(); Text("No longer in Purist").font(.footnote).foregroundStyle(.orange) }
					}.accessibilityIdentifier("slot")
				}
				.onDelete { at in var s = preferences.slots; s.remove(atOffsets: at); preferences.set(s) }
				.onMove { from, to in var s = preferences.slots; s.move(fromOffsets: from, toOffset: to); preferences.set(s) }
			} footer: { Text("Home is always first. Up to \(Preferences.most) more can follow it. What is no longer in Purist is left out of the tab bar.") }
			Button("Add…", systemImage: "plus") { adding = true }.disabled(preferences.slots.count >= Preferences.most).accessibilityIdentifier("addSlot")
		}
		.environment(\.editMode, .constant(.active))
		.navigationTitle("Tab Bar").navigationBarTitleDisplayMode(.inline)
		.sheet(isPresented: $adding) { SlotPicker() }
	}
}
private struct SlotPicker: View {
	@Environment(AppModel.self) private var model
	@Environment(Preferences.self) private var preferences
	@Environment(\.dismiss) private var dismiss
	@State private var typed = ""
	var body: some View {
		let used = Set(preferences.slots.map(\.route))
		NavigationStack {
			List(model.snapshot?.jump(typed).filter { !used.contains($0.route) } ?? [], id: \.route) { p in
				Button { preferences.set(preferences.slots + [Slot(route: p.route, name: p.title)]); dismiss() } label: {
					HStack { Image(systemName: model.snapshot?.place(p.route)?.symbol ?? "folder").foregroundStyle(.tint).modifier(IconWidth()); PlaceLabel(name: p.title, label: p.label, dimmed: p.dimmed) }
				}.buttonStyle(.plain).accessibilityIdentifier("pickSlot")
			}
			.searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always)).autocorrectionDisabled()
			.navigationTitle("Add to Tab Bar").navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
		}
	}
}

/// The Mac picks these in a file panel. Here there are no files to see, so the note's path is typed and the server checks it.
struct ListNotesSettings: View {
	@Environment(AppModel.self) private var model
	@Environment(Preferences.self) private var preferences
	@State private var path = ""
	@State private var problem: String?
	@State private var checking = false
	var body: some View {
		List {
			Section {
				ForEach(preferences.listNotes, id: \.self) { Text($0) }.onDelete { preferences.listNotes.remove(atOffsets: $0) }
				HStack {
					TextField("Folder/Note", text: $path).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.done).onSubmit(add).accessibilityIdentifier("listPath")
					if checking { ProgressView() } else { Button("Add", action: add).disabled(path.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("addList") }
				}
				if let problem { Text(problem).foregroundStyle(.red).accessibilityIdentifier("listProblem") }
			} footer: { Text("Notes that quick add can put plain lines in, such as a shopping list. Type where the note is in the vault, with its folder.") }
		}.navigationTitle("List Notes").navigationBarTitleDisplayMode(.inline)
	}
	private func add() {
		var note = path.trimmingCharacters(in: .whitespacesAndNewlines)
		while note.hasPrefix("/") { note.removeFirst() }
		guard !note.isEmpty else { return }
		if !note.lowercased().hasSuffix(".md") { note += ".md" }
		guard !preferences.listNotes.contains(note) else { path = ""; return }
		checking = true
		Task {
			let answer = await model.client.read("lists.headings", ["path": .string(note)])
			checking = false
			switch answer {
			case .finished: preferences.listNotes.append(note); path = ""; problem = nil
			case .rejected(let e): problem = e.message
			case .neverRan(let why), .unknown(let why), .pending(let why): problem = why
			}
		}
	}
}
