import Foundation

/// Tasks saved by the share extension, one file each, until the app has them in its queue. Each file is an
/// `OutboxItem` with its key, so however often it is sent it is added once.
public struct ShareBox: Sendable {
	public let folder: URL
	public init(folder: URL) { self.folder = folder }

	/// The extension's item: always the Inbox.
	public static func item(title: String, note: String) -> OutboxItem {
		var entry = Entry()
		entry.text = title
		entry.note = note
		var item = OutboxItem(entry: entry)
		item.key = RequestID()
		return item
	}
	private func file(_ item: OutboxItem) -> URL { folder.appendingPathComponent("\(item.id.uuidString).json") }

	public func save(_ item: OutboxItem) throws {
		try PrivateFile.write(JSONEncoder().encode(item), to: file(item))
		#if os(iOS)
		// Sharing works, and the app can send, whenever the phone has been unlocked once since it started.
		try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: file(item).path)
		#endif
	}
	public func remove(_ item: OutboxItem) { try? FileManager.default.removeItem(at: file(item)) }

	/// One try, from the extension. The file goes only when Purist has the task. What was refused is marked, and the app shows it.
	/// True once it is added.
	public func send(_ item: OutboxItem, with transport: Transport) async -> Bool {
		guard let key = item.key else { return false }
		var sent = item
		// Written first: if the extension is stopped now, nobody knows whether it ran.
		sent.uncertainSince = Date()
		sent.sender = transport.sender
		guard (try? save(sent)) != nil else { return false }
		func put(_ changed: OutboxItem) {
			// The app may have taken it meanwhile, and then it is the app's to settle.
			if FileManager.default.fileExists(atPath: file(item).path) { try? save(changed) }
		}
		switch await transport.write(key, item.method, item.params, readOnly: false) {
		case .finished: remove(item); return true
		case .neverRan: put(item)
		case .rejected(let e) where ["read_only", "unauthorized"].contains(e.code): put(item)
		case .rejected(let e):
			var refused = item
			refused.state = .attention(reason: e.message, unknown: nil)
			put(refused)
		case .unknown(let why):
			var open = item
			open.state = .attention(reason: why, unknown: key)
			put(open)
		case .pending: break
		}
		return false
	}

	/// Moves what the extension left into the queue. Each file goes only once its task is saved there.
	/// Returns the files that could not be read, which are kept and put aside.
	@MainActor
	public func adopt(into outbox: Outbox) -> [URL] {
		var unreadable: [URL] = []
		var found: [(OutboxItem, URL)] = []
		for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where url.pathExtension == "json" && !url.lastPathComponent.hasPrefix(".") {
			guard let data = try? Data(contentsOf: url) else { continue }
			if let item = try? JSONDecoder().decode(OutboxItem.self, from: data) { found.append((item, url)) } else {
				let aside = url.appendingPathExtension("unreadable")
				if (try? FileManager.default.moveItem(at: url, to: aside)) != nil { unreadable.append(aside) }
			}
		}
		for (item, url) in found.sorted(by: { $0.0.createdAt < $1.0.createdAt }) where (try? outbox.enqueue([item])) != nil { try? FileManager.default.removeItem(at: url) }
		return unreadable
	}
}

/// What another app handed over, and the task it makes.
public struct Shareable: Sendable {
	public var title: String?
	public var pageTitle: String?
	public var selection: String?
	public var urls: [String] = []
	public var texts: [String] = []
	public init() {}

	/// The title is the page's, or the first line of the text. The link and the rest of the text are the note.
	public var task: (title: String, note: String) {
		func clean(_ s: String?) -> String? { s.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } }
		func once(_ all: [String]) -> [String] { all.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
		var urls = once(urls.compactMap(clean)), texts = once((texts + [selection].compactMap { $0 }).compactMap(clean))
		// Some apps share the link as text, alone or as well.
		for t in texts where !t.contains(where: \.isWhitespace) && (t.hasPrefix("https://") || t.hasPrefix("http://")) { if !urls.contains(t) { urls.append(t) } }
		texts.removeAll { urls.contains($0) }
		var name = clean(pageTitle) ?? clean(title)
		texts.removeAll { $0 == name }
		if name == nil, let first = texts.first {
			let lines = first.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
			name = clean(lines[0])
			texts[0] = lines.count > 1 ? clean(lines[1]) ?? "" : ""
		}
		let line = (name ?? urls.first ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
		let note = urls.filter { $0 != line } + texts.filter { !$0.isEmpty }
		return (line, note.joined(separator: "\n"))
	}
}
