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
