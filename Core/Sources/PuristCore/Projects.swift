import Foundation

/// Changes to projects. Purist writes the notes; this only says what is wanted.
@MainActor
public final class Projects {
	private let actions: Actions
	private let store: Store
	/// A project's note has a new path.
	public var onRenamed: (String, String) -> Void = { _, _ in }
	/// Other tasks wait for one that is about to become a project. Asks whether to go on.
	public var onDependents: ([String], @escaping (Bool) -> Void) -> Void = { $1(false) }
	public init(actions: Actions, store: Store) { self.actions = actions; self.store = store }

	private func name(_ path: String) -> String { store.snapshot?.project(path)?.name ?? path }

	public func rename(_ path: String, to new: String) {
		let old = name(path)
		guard new != old else { return }
		store.showEarly { s in if let i = s.projects.firstIndex(where: { $0.path == path }) { s.projects[i].name = new } }
		actions.change("projects.rename", ["path": .string(path), "name": .string(new)], title: "\(old) → \(new)", what: "Rename project") { [onRenamed] result in
			if let to = result?["projectPath"]?.string ?? result?["project"]?["path"]?.string, to != path { onRenamed(path, to) }
		}
	}
	/// `place` is where it goes among the projects beside it.
	public func update(_ path: String, _ changes: [String: JSONValue], place: JSONValue? = nil) {
		var p: [String: JSONValue] = ["path": .string(path), "changes": .object(changes)]
		if let place { p["place"] = place }
		store.showEarly { s in
			guard let i = s.projects.firstIndex(where: { $0.path == path }) else { return }
			for (key, value) in changes {
				switch key {
				case "status": s.projects[i].status = value.string ?? ""
				case "due": s.projects[i].due = value.string
				case "start": s.projects[i].start = value.string
				case "sequential": s.projects[i].sequential = value == true
				case "area": s.projects[i].area = value.string
				case "parent": s.projects[i].parentPath = value.string
				default: break
				}
			}
		}
		actions.change("projects.update", .object(p), title: name(path), what: "Change project")
	}
	public func create(_ name: String, area: String?, parent: String?, status: String, sequential: Bool, then: @escaping (String?) -> Void) {
		var p: [String: JSONValue] = ["name": .string(name), "status": .string(status), "sequential": .bool(sequential), "area": area.json]
		if let parent { p["parent"] = .string(parent) }
		actions.change("projects.create", .object(p), title: name, what: "New project", keep: true) { result in then(result?["projectPath"]?.string ?? result?["project"]?["path"]?.string) }
	}
	public func turnIntoProject(_ id: TaskID, name: String, status: String, area: String?, parent: String?, sequential: Bool, allowDependents: Bool = false, then: @escaping (String?) -> Void) {
		guard let task = actions.task(id) else { return then(nil) }
		var p: [String: JSONValue] = ["ref": task.ref.json, "name": .string(name), "status": .string(status), "sequential": .bool(sequential)]
		if let area { p["area"] = .string(area) }
		if let parent { p["parent"] = .string(parent) }
		if allowDependents { p["allowDependents"] = true }
		var waiting: [String]?
		actions.change("tasks.toProject", .object(p), title: task.text, what: "Turn into project", refused: { e in
			guard e.code == "has_dependents" else { return false }
			waiting = (e.details?["titles"]?.array ?? []).compactMap(\.string)
			return true
		}) { [self] result in
			guard let waiting else { return then(result?["projectPath"]?.string) }
			onDependents(waiting) { [self] go in
				guard go else { return then(nil) }
				turnIntoProject(id, name: name, status: status, area: area, parent: parent, sequential: sequential, allowDependents: true, then: then)
			}
		}
	}
}
