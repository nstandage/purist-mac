import Foundation

extension Favorite {
	var json: JSONValue {
		switch self {
		case .project(let path): ["type": "project", "path": .string(path)]
		case .tag(let tag): ["type": "tag", "tag": .string(tag)]
		case .perspective(let id): ["type": "perspective", "id": .string(id)]
		}
	}
	/// What can be a favorite: anything but the Inbox and Upcoming.
	public init?(_ route: Route) {
		switch route {
		case .project(let path): self = .project(path: path)
		case .tag(let tag): self = .tag(tag)
		case .perspective(let id): self = .perspective(id: id)
		case .inbox, .upcoming: return nil
		}
	}
	func isSame(_ other: Favorite) -> Bool {
		if case .tag(let a) = self, case .tag(let b) = other { return a.lowercased() == b.lowercased() }
		return self == other
	}
}

extension Snapshot {
	public func isFavorite(_ f: Favorite) -> Bool { favorites.contains { $0.favorite.isSame(f) } }
	func entry(_ f: Favorite) -> FavoriteEntry? {
		switch f {
		case .project(let path): project(path).map { FavoriteEntry(favorite: f, name: $0.name, icon: "folder", count: 0) }
		case .tag(let tag): tags.first { $0.tag.lowercased() == tag.lowercased() }.map { FavoriteEntry(favorite: f, name: $0.name, icon: "tag", count: $0.count) }
		case .perspective(let id): perspectives.first { $0.id == id }.map { FavoriteEntry(favorite: f, name: $0.name, icon: $0.icon, count: 0) }
		}
	}
	/// The favorites with one put at a place counted in the list as it is now, or at the end.
	func favorites(placing f: Favorite, at index: Int?) -> [FavoriteEntry] {
		var all = favorites
		var at = min(index ?? all.count, all.count)
		let old = all.firstIndex { $0.favorite.isSame(f) }
		guard let entry = old.map({ all[$0] }) ?? entry(f) else { return all }
		if let old { all.remove(at: old); if old < at { at -= 1 } }
		all.insert(entry, at: min(at, all.count))
		return all
	}
}

/// What a perspective is, while it is being edited.
public struct PerspectiveDraft: Hashable, Sendable {
	public var name = "", icon = "layers", query = "not done", groupBy = "none", onlyAvailable = false
	public init() {}
	public init(_ p: Perspective) { name = p.name; icon = p.icon; query = p.query; groupBy = p.groupBy; onlyAvailable = p.onlyAvailable }
	/// In Purist's order, with its names for them.
	public static let groupings = [("none", "None"), ("dueDate", "Due date"), ("dueStatus", "Due status"), ("project", "Project"), ("area", "Area"), ("priority", "Priority"), ("tag", "Tag"), ("folder", "Folder")]
	var json: JSONValue {
		let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
		return ["name": .string(name.isEmpty ? "Untitled" : name), "icon": .string(icon.trimmingCharacters(in: .whitespacesAndNewlines)), "query": .string(query), "groupBy": .string(groupBy), "onlyAvailable": .bool(onlyAvailable)]
	}
}

/// Favorites and perspectives. Purist keeps them in its settings, so they can't be undone.
@MainActor
public final class Lists {
	private let actions: Actions
	private let store: Store
	public init(actions: Actions, store: Store) { self.actions = actions; self.store = store }

	private func set(_ change: @escaping (Snapshot) -> [FavoriteEntry]) {
		guard actions.offline == nil, let s = store.snapshot else { return actions.change("favorites.set", [:], title: "Favorites", what: "Change favorites", undoable: false) }
		let wanted = change(s)
		guard wanted != s.favorites else { return }
		store.showEarly { $0.favorites = wanted }
		actions.change("favorites.set", ["favorites": .array(wanted.map(\.favorite.json))], title: "Favorites", what: "Change favorites", undoable: false)
	}
	public func toggle(_ f: Favorite) {
		set { s in s.isFavorite(f) ? s.favorites.filter { !$0.favorite.isSame(f) } : s.favorites(placing: f, at: nil) }
	}
	/// Adds a favorite at a place, or moves it there.
	public func place(_ f: Favorite, at index: Int) { set { $0.favorites(placing: f, at: index) } }

	/// Purist's own switch: tasks also show in Upcoming on the day they start.
	public func setShowOnStartDay(_ on: Bool) { actions.change("settings.update", ["showOnStartDay": .bool(on)], title: "Show on start day", what: "Change settings", undoable: false) }

	/// How many tasks a query finds, or what is wrong with it. Nil when Purist can't say now.
	public func preview(_ query: String) async -> (count: Int, error: String?)? {
		guard case .finished(let answer) = await store.bridge.read("perspectives.preview", ["query": .string(query)]) else { return nil }
		guard case .number(let n)? = answer.json["count"] else { return nil }
		return (Int(n), answer.json["error"]?.string)
	}
	/// Calls back with its id, or why it was not saved.
	public func save(_ d: PerspectiveDraft, over old: Perspective?, then: @escaping (Result<String, PuristError>) -> Void) {
		var why: PuristError?
		var p: [String: JSONValue] = ["perspective": d.json]
		if let old { p["id"] = .string(old.id); p["ifMatch"] = .string(old.revision) }
		actions.change(old == nil ? "perspectives.create" : "perspectives.update", .object(p), title: d.name, what: old == nil ? "New perspective" : "Edit perspective", undoable: false, refused: { why = $0; return true }) { result in
			if let id = result?["perspective"]?["id"]?.string { return then(.success(id)) }
			then(.failure(why ?? PuristError(code: "not_saved", message: "It was not saved.")))
		}
	}
	public func delete(_ p: Perspective, then: @escaping (Bool) -> Void) {
		actions.change("perspectives.delete", ["id": .string(p.id), "ifMatch": .string(p.revision)], title: p.name, what: "Delete perspective", undoable: false) { then($0 != nil) }
	}
}
