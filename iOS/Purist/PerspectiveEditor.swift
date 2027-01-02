import PuristCore
import SwiftUI

/// Makes or changes a perspective. What was typed stays until it has been saved or given up.
struct PerspectiveEditor: View {
	@Environment(AppModel.self) private var model
	@Environment(\.dismiss) private var dismiss
	@State private var original: Perspective?
	@State private var draft: PerspectiveDraft
	@State private var start: PerspectiveDraft
	@State private var preview = ""
	@State private var hasError = false
	@State private var isSaving = false
	@State private var problem: String?
	@State private var failures = 0
	@State private var asking = false

	init(original: Perspective?) {
		let d = original.map(PerspectiveDraft.init) ?? PerspectiveDraft()
		_original = State(initialValue: original)
		_draft = State(initialValue: d)
		_start = State(initialValue: d)
	}

	var body: some View {
		NavigationStack { ScrollViewReader { scroll in
			Form {
				if let problem { Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red).accessibilityIdentifier("perspectiveProblem") }.id("problem") }
				Section {
					TextField("Name", text: $draft.name).accessibilityIdentifier("perspectiveName")
					HStack { TextField("Icon", text: $draft.icon, prompt: Text("star")).textInputAutocapitalization(.never).autocorrectionDisabled(); Image(systemName: Icon.name(lucide: draft.icon)).foregroundStyle(.tint) }
				} footer: { Text("A Lucide icon name, such as star, flag or clock. The closest one this device has is shown.") }
				Section {
					TextEditor(text: $draft.query).font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight: 130).accessibilityLabel("Tasks query").accessibilityIdentifier("query")
					Text(preview).foregroundStyle(hasError ? .red : .secondary).accessibilityIdentifier("preview")
				} header: { Text("Tasks query") } footer: { Text("Filters, sort and limit apply. “hide”, “show”, “short mode” and “group by” lines have no effect: use Group by below.") }
				Section {
					Picker("Group by", selection: $draft.groupBy) { ForEach(PerspectiveDraft.groupings, id: \.0) { Text($0.1).tag($0.0) } }
					Toggle("Only available", isOn: $draft.onlyAvailable)
				} footer: { Text("Only available hides future start dates, blocked tasks, projects that are not active, and all but the first open task in sequential projects. Due today and overdue always show.") }
				if let original {
					Section { Button("Delete Perspective…", role: .destructive) { Alerts.ask(.deleting(original)) { remove(original) } } }
				}
			}
			// Save can be pressed from further down, where the reason would not be seen.
			.onChange(of: failures) { withAnimation { scroll.scrollTo("problem", anchor: .top) } }
			.navigationTitle(original == nil ? "New Perspective" : "Edit Perspective").navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button("Cancel") { if draft == start { dismiss() } else { asking = true } } }
				ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(isSaving || model.offline != nil).accessibilityIdentifier("savePerspective") }
			}
			.confirmationDialog("Discard your changes?", isPresented: $asking, titleVisibility: .visible) { Button("Discard", role: .destructive) { leave() } } message: { Text("This perspective has not been saved.") }
		} }
		.interactiveDismissDisabled(draft != start)
		.onChange(of: draft) { model.journal.set("perspective", draft == start ? nil : .init(title: "Perspective “\(draft.name)”", text: draft.query)) }
		.task(id: draft.query) {
			try? await Task.sleep(for: .milliseconds(preview.isEmpty ? 0 : 300))
			guard !Task.isCancelled else { return }
			let found = await model.lists.preview(draft.query)
			guard !Task.isCancelled else { return }
			hasError = found?.error != nil
			preview = found.map { $0.error ?? "\($0.count) open task\($0.count == 1 ? "" : "s") match." } ?? "Purist can’t check this now."
		}
	}
	private func leave() { model.journal.set("perspective", nil); start = draft; dismiss() }
	private func save() {
		if let why = model.offline { problem = "\(why) Nothing was saved."; failures += 1; return }
		isSaving = true
		problem = nil
		model.lists.save(draft, over: original) { result in
			isSaving = false
			switch result {
			case .success(let id):
				leave()
				model.navigator.go(.perspective(id))
			case .failure(let e):
				problem = e.message
				failures += 1
				guard e.code == "perspective_changed", let now = try? e.details?["current"]?.decode(Perspective.self) else { return }
				original = now
				problem = "\(e.message) Save again to replace that version with this one."
			}
		}
	}
	private func remove(_ p: Perspective) {
		model.lists.delete(p) { if $0 { leave(); model.navigator.left(.perspective(p.id)) } }
	}
}
