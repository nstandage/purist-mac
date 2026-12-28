import Foundation

/// The last snapshot, kept on disk so the app has something to show before Obsidian answers.
public struct SnapshotCache: Sendable {
	public struct Saved: Codable, Sendable {
		public var readAt: Date
		public var vault: String
		public var snapshot: Snapshot
	}
	let file: URL
	public init(file: URL) { self.file = file }

	/// Nil when there is none, it is for another vault, or it came from a version with other fields.
	public func load(vault: String) -> Saved? {
		guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return nil }
		return saved.vault == vault ? saved : nil
	}
	public func save(_ saved: Saved) throws { try PrivateFile.write(JSONEncoder().encode(saved), to: file) }
}

/// Files only this user can read, replaced in one step.
public enum PrivateFile {
	public static func write(_ data: Data, to file: URL) throws {
		let folder = file.deletingLastPathComponent()
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
		let temp = folder.appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString)")
		let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
		guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
		let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
		do {
			try handle.write(contentsOf: data)
			// On disk before it replaces the old one, so a crash leaves one or the other.
			try handle.synchronize()
			guard rename(temp.path, file.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
		} catch {
			unlink(temp.path)
			throw error
		}
	}
}
