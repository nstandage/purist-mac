import AppKit
import PuristCore
import SwiftUI

/// Makes or changes a perspective. What was typed stays until it has been saved or given up.
@MainActor
final class PerspectiveEditor: NSObject, ObservableObject, NSWindowDelegate {
	static let shared = PerspectiveEditor()
	@Published var draft = PerspectiveDraft() { didSet { if draft != oldValue { changed(oldValue) } } }
	@Published private(set) var preview = ""
	@Published private(set) var hasError = false
	@Published private(set) var isSaving = false
	@Published private(set) var problem: String?
	private(set) var original: Perspective?
	private var start = PerspectiveDraft()
	private var checking: Task<Void, Never>?
	private var window: NSWindow?
	private var lists: Lists { AppModel.shared.lists }
	private var journal: Journal { AppModel.shared.journal }
	/// Off while tests drive the app.
	var showsWindow = true

	func open(_ p: Perspective?) {
		// One at a time: never over something half done.
		if window?.isVisible == true, draft != start { window?.makeKeyAndOrderFront(nil); NSSound.beep(); return }
		original = p
		start = p.map(PerspectiveDraft.init) ?? PerspectiveDraft()
		draft = start
		problem = nil
		check(after: 0)
		guard showsWindow else { return }
		if window == nil {
			let w = NSWindow(contentViewController: NSHostingController(rootView: PerspectiveForm(editor: self)))
			w.styleMask = [.titled, .closable, .resizable]
			w.isReleasedWhenClosed = false
			w.delegate = self
			w.center()
			window = w
		}
		window?.title = p == nil ? "New Perspective" : "Edit Perspective"
		window?.makeKeyAndOrderFront(nil)
	}
	private func changed(_ old: PerspectiveDraft) {
		journal.set("perspective", draft == start ? nil : .init(title: "Perspective “\(draft.name)”", text: draft.query))
		if draft.query != old.query { check(after: 300) }
	}
	private func check(after ms: UInt64) {
		checking?.cancel()
		let query = draft.query
		checking = Task { [weak self] in
			try? await Task.sleep(nanoseconds: ms * 1_000_000)
			guard !Task.isCancelled else { return }
			let found = await self?.lists.preview(query)
			guard let self, !Task.isCancelled else { return }
			hasError = found?.error != nil
			preview = found.map { $0.error ?? "\($0.count) open task\($0.count == 1 ? "" : "s") match." } ?? "Purist can’t check this now."
		}
	}
	func save() {
		guard !isSaving else { return }
		if let why = AppModel.shared.actions.offline { problem = "\(why) Nothing was saved."; return }
		isSaving = true
		problem = nil
		lists.save(draft, over: original) { [self] result in
			isSaving = false
			switch result {
			case .success(let id):
				start = draft
				journal.set("perspective", nil)
				window?.close()
				AppModel.shared.window?.go(.perspective(id))
			case .failure(let e):
				problem = e.message
				guard e.code == "perspective_changed", let now = try? e.details?["current"]?.decode(Perspective.self) else { return }
				original = now
				problem = "\(e.message) Save again to replace that version with this one."
			}
		}
	}
	func delete() {
		guard let original else { return }
		Ask.deleting(original) { [self] in
			start = draft
			journal.set("perspective", nil)
			window?.close()
		}
	}
	func cancel() { if let window { window.performClose(nil) } }
	func windowShouldClose(_ sender: NSWindow) -> Bool {
		guard draft != start else { return true }
		Alerts.confirm("Discard your changes?", "This perspective has not been saved.", button: "Discard", destructive: true) { [self] in
			draft = start
			sender.close()
		}
		return false
	}
}

struct PerspectiveForm: View {
	@ObservedObject var editor: PerspectiveEditor
	var body: some View {
		VStack(spacing: 0) {
			Form {
				TextField("Name", text: $editor.draft.name)
				HStack {
					TextField("Icon", text: $editor.draft.icon, prompt: Text("star"))
					if let icon = Icons.symbol(lucide: editor.draft.icon) { Image(nsImage: icon) }
				}.help("A Lucide icon name, such as star, flag or clock. The Mac shows the closest one it has.")
				Section {
					TextEditor(text: $editor.draft.query).font(.body.monospaced()).autocorrectionDisabled().frame(minHeight: 150).accessibilityLabel("Tasks query")
					Text(editor.preview).foregroundStyle(editor.hasError ? .red : .secondary).textSelection(.enabled)
				} header: { Text("Tasks query") } footer: {
					Text("Filters, sort and limit apply. “hide”, “show”, “short mode” and “group by” lines have no effect: use Group by below.").foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
				}
				Picker("Group by", selection: $editor.draft.groupBy) { ForEach(PerspectiveDraft.groupings, id: \.0) { Text($0.1).tag($0.0) } }
				Toggle(isOn: $editor.draft.onlyAvailable) {
					Text("Only available")
					Text("Hides future start dates, blocked tasks, projects that are not active, and all but the first open task in sequential projects. Due today and overdue always show.")
				}
			}.formStyle(.grouped)
			if let problem = editor.problem { Text(problem).foregroundStyle(.red).padding(.horizontal) }
			HStack {
				if editor.original != nil { Button("Delete…", role: .destructive, action: editor.delete) }
				Spacer()
				Button("Cancel", action: editor.cancel).keyboardShortcut(.cancelAction)
				Button("Save", action: editor.save).keyboardShortcut(.defaultAction).disabled(editor.isSaving)
			}.padding()
		}.frame(minWidth: 520, minHeight: 640)
	}
}
