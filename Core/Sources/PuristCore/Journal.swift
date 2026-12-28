import Foundation

/// Text being typed in the main window, on disk until it is saved or given up. Whatever is left when
/// the app opens was cut off, and goes to Needs attention.
@MainActor
public final class Journal {
	public struct Entry: Codable, Hashable, Sendable {
		public var title: String
		public var text: String
		public init(title: String, text: String) { self.title = title; self.text = text }
	}
	private let file: URL
	private var entries: [String: Entry] = [:]
	public private(set) var leftOver: [Entry] = []

	public init(file: URL) {
		self.file = file
		leftOver = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: file))).map { $0.sorted { $0.key < $1.key }.map(\.value) } ?? []
	}
	/// `nil` once it is saved or given up.
	public func set(_ key: String, _ entry: Entry?) {
		guard entries[key] != entry else { return }
		entries[key] = entry
		try? PrivateFile.write(JSONEncoder().encode(entries), to: file)
	}
	/// Hands over what was left, once it is safe in the queue.
	public func adopt(into outbox: Outbox) {
		let kept = leftOver.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map { e -> OutboxItem in
			let lines = e.text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
			let one = lines.count == 1
			var params: [String: JSONValue] = ["fields": ["text": .string(one ? lines[0].trimmingCharacters(in: .whitespaces) : e.title)], "projectPath": .null]
			if !one { params["notes"] = .string(e.text) }
			var item = OutboxItem(method: "tasks.add", params: .object(params), title: e.text, detail: e.title, waits: true)
			item.state = .attention(reason: "You were typing this when the app closed. Try Again adds it to the Inbox.", unknown: nil)
			return item
		}
		if !kept.isEmpty { guard (try? outbox.enqueue(kept)) != nil else { return } }
		leftOver = []
		if entries.isEmpty { try? FileManager.default.removeItem(at: file) }
	}
}
