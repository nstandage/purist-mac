#if os(macOS)
import CoreServices
import Foundation

/// Says when notes in the vault change, by hand, by sync or by another plugin. Only watches.
public final class VaultWatcher: @unchecked Sendable {
	private var stream: FSEventStreamRef?
	private let vault: String
	private let changed: @Sendable () -> Void
	private let queue = DispatchQueue(label: "purist.vault-watcher")
	private var pending: DispatchWorkItem?

	public init(vault: String, changed: @escaping @Sendable () -> Void) {
		self.vault = vault
		self.changed = changed
		var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
		let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
			guard let info, let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] else { return }
			let me = Unmanaged<VaultWatcher>.fromOpaque(info).takeUnretainedValue()
			if paths.prefix(count).contains(where: { VaultWatcher.matters($0, vault: me.vault) }) { me.soon() }
		}
		stream = FSEventStreamCreate(
			nil, callback, &context, [vault] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
			FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes))
		if let stream {
			FSEventStreamSetDispatchQueue(stream, queue)
			FSEventStreamStart(stream)
		}
	}

	deinit {
		if let stream {
			FSEventStreamStop(stream)
			FSEventStreamInvalidate(stream)
			FSEventStreamRelease(stream)
		}
	}

	/// Notes, and Purist's own settings. Not the workspace files Obsidian writes all the time.
	static func matters(_ path: String, vault: String) -> Bool {
		guard path.hasPrefix(vault + "/") else { return path == vault }
		let inside = path.dropFirst(vault.count + 1)
		if inside == ".obsidian/plugins/purist/data.json" { return true }
		if inside.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { return false }
		return inside.hasSuffix(".md") || !inside.split(separator: "/").last!.contains(".")
	}

	private func soon() {
		pending?.cancel()
		let work = DispatchWorkItem { [changed] in changed() }
		pending = work
		queue.asyncAfter(deadline: .now() + 0.5, execute: work)
	}
}
#endif
