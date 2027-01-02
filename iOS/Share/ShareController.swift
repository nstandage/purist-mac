import PuristCore
import SwiftUI
import UniformTypeIdentifiers

/// UIKit: a share extension starts in a view controller. Everything in it is SwiftUI.
final class ShareController: UIViewController {
	private let model = ShareModel()
	override func viewDidLoad() {
		super.viewDidLoad()
		model.close = { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
		model.cancel = { [weak self] in self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled)) }
		let host = UIHostingController(rootView: ShareView(model: model))
		addChild(host)
		host.view.frame = view.bounds
		host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		view.addSubview(host.view)
		host.didMove(toParent: self)
		let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
		Task { await model.read(items) }
	}
}

@MainActor @Observable
final class ShareModel {
	var title = ""
	var note = ""
	private(set) var isReading = true
	private(set) var isSaving = false
	private(set) var problem: String?
	@ObservationIgnored var close: () -> Void = {}
	@ObservationIgnored var cancel: () -> Void = {}

	func read(_ items: [NSExtensionItem]) async {
		var found = Shareable()
		for item in items {
			found.title = found.title ?? item.attributedTitle?.string
			if let text = item.attributedContentText?.string { found.texts.append(text) }
			for p in item.attachments ?? [] {
				if p.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier), let d = try? await p.loadItem(forTypeIdentifier: UTType.propertyList.identifier) as? NSDictionary, let page = d[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any] {
					found.pageTitle = page["title"] as? String
					found.selection = page["selection"] as? String
					if let u = page["url"] as? String { found.urls.append(u) }
				} else if p.hasItemConformingToTypeIdentifier(UTType.url.identifier), let u = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
					if !u.isFileURL { found.urls.append(u.absoluteString) }
				} else if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier), let t = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) {
					if let s = t as? String { found.texts.append(s) } else if let d = t as? Data, let s = String(data: d, encoding: .utf8) { found.texts.append(s) } else if let u = t as? URL, let s = try? String(contentsOf: u, encoding: .utf8) { found.texts.append(s) }
				}
			}
		}
		let task = found.task
		// Not over something typed meanwhile.
		if title.isEmpty { title = task.title }
		if note.isEmpty { note = task.note }
		isReading = false
	}

	func save() {
		guard !isSaving else { return }
		guard let box = Shared.box else { problem = "This copy of Purist was signed without what sharing needs. Nothing was saved."; return }
		let item = ShareBox.item(title: title, note: note)
		do { try box.save(item) } catch { problem = "It could not be saved on this device. \(error.localizedDescription)"; return }
		isSaving = true
		Task {
			// On disk from here. One try, and the app sees to the rest the next time it is open.
			var times = HTTPClient.Times()
			times.write = 6
			let client = HTTPClient(access: Shared.access, words: Shared.words, onlyVaults: Shared.onlyVaults, times: times)
			_ = await box.send(item, with: client)
			close()
		}
	}
}

struct ShareView: View {
	@Bindable var model: ShareModel
	@FocusState private var focused: Bool
	var body: some View {
		NavigationStack {
			Form {
				if let p = model.problem { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
				Section { TextField("Task", text: $model.title, axis: .vertical).font(.title3).focused($focused).accessibilityIdentifier("shareTitle") }
				Section("Note") { TextEditor(text: $model.note).frame(minHeight: 90).accessibilityLabel("Note").accessibilityIdentifier("shareNote") }
				Section { LabeledContent("Project", value: "Inbox") }
			}
			.disabled(model.isSaving)
			.overlay { if model.isReading || model.isSaving { ProgressView() } }
			.navigationTitle("New Task").navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.cancel() }.disabled(model.isSaving) }
				ToolbarItem(placement: .confirmationAction) { Button("Save") { model.save() }.disabled(model.isSaving || model.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("shareSave") }
			}
		}
	}
}
