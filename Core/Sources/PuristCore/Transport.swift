import Foundation

/// How the app reaches Purist: through Obsidian's command line on the Mac, or through the server.
public protocol Transport: AnyObject, Sendable {
	/// Whose lists these are, so a saved snapshot is never shown for another vault.
	var source: String { get }
	var words: Words { get }
	/// A change sent again with the same key is never made twice. Without this every attempt is a new request,
	/// and what became of an earlier one is asked with `settle`.
	var reusesKeys: Bool { get }
	/// Who changes are sent as. Another server, or another token, does not know the keys used before.
	var sender: String { get }

	/// A call that only reads. Never `unknown` or `pending`: it can always be made again.
	func read(_ method: String, _ params: JSONValue) async -> CallOutcome
	/// A change. The caller has saved `id` first.
	func write(_ id: RequestID, _ method: String, _ params: JSONValue, readOnly: Bool) async -> CallOutcome
	func settle(_ id: RequestID, sentAt: Date) async -> CallOutcome
	/// An answer has come for a change that was given up on.
	func hasAnswer(_ id: RequestID) -> Bool
	/// The outcome is saved, so nothing more about it needs keeping.
	func forget(_ id: RequestID)
	func clean(keeping ids: Set<RequestID>)
}

extension Transport {
	public func read(_ method: String) async -> CallOutcome { await read(method, [:]) }
	public func settle(_ id: RequestID, sentAt: Date) async -> CallOutcome { .unknown("Nobody can say what became of this.") }
	public func hasAnswer(_ id: RequestID) -> Bool { false }
	public func forget(_ id: RequestID) {}
	public func clean(keeping ids: Set<RequestID>) {}
}

/// What messages call this device, and whatever it is that can't be reached.
public struct Words: Hashable, Sendable {
	public var device: String
	public var peer: String
	public init(device: String, peer: String) { self.device = device; self.peer = peer }
}
