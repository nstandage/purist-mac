import Foundation

/// A place in a list. The same task can be listed twice, in two sections or under its parent and on its own.
public struct RowID: Hashable, Codable, Sendable {
	public var section: String
	/// The task, preceded by those it is listed under.
	public var chain: [TaskID]
	public var task: TaskID { chain.last! }
	public init(section: String, chain: [TaskID]) { self.section = section; self.chain = chain }
}

public struct ListRow: Hashable, Sendable {
	/// How the row reads once it no longer belongs in the view.
	public enum Standing: Hashable, Sendable { case listed, completed, cancelled, left }
	public var id: RowID
	public var task: PuristTask
	public var depth: Int
	public var dimmed: Bool
	public var source: String?
	public var crumb: String?
	public var open: Bool
	public var standing: Standing = .listed
	public init(id: RowID, task: PuristTask, depth: Int, dimmed: Bool, source: String?, crumb: String?, open: Bool) {
		self.id = id; self.task = task; self.depth = depth; self.dimmed = dimmed; self.source = source; self.crumb = crumb; self.open = open
	}
	public var canOpen: Bool { !task.kids.isEmpty || !task.notes.isEmpty }
}

public struct DueProject: Hashable, Sendable {
	public var section: String
	public var project: Project
	public var open: Bool
	public var late: Bool
}

public enum ListItem: Hashable, Identifiable, Sendable {
	case header(section: String, title: String)
	case dueProject(DueProject)
	case row(ListRow)
	/// A named section with nothing in it.
	case nothing(section: String)
	/// A task being typed.
	case draft(NewRow)

	/// What stays the same about an item from one refresh to the next.
	public enum ID: Hashable, Sendable { case header(String), dueProject(String, String), row(RowID), nothing(String), draft(UUID) }
	public var id: ID {
		switch self {
		case .header(let s, _): .header(s)
		case .dueProject(let d): .dueProject(d.section, d.project.path)
		case .row(let r): .row(r.id)
		case .nothing(let s): .nothing(s)
		case .draft(let n): .draft(n.id)
		}
	}
	/// The section it is in.
	public var section: String {
		switch self {
		case .header(let s, _), .nothing(let s): s
		case .dueProject(let d): d.section
		case .row(let r): r.id.section
		case .draft(let n): n.section
		}
	}
	public var row: ListRow? { if case .row(let r) = self { return r }; return nil }
}

/// A task being typed in the list, before Purist has it.
public struct NewRow: Hashable, Sendable {
	public var id = UUID()
	public var section: String
	/// The tasks it will be under.
	public var above: [TaskID]
	public var depth: Int
	public init(section: String, above: [TaskID], depth: Int) { self.section = section; self.above = above; self.depth = depth }
}

public struct ListContent: Hashable, Sendable {
	public var route: Route
	public var title: String
	public var empty: String
	public var error: String?
	public var items: [ListItem]
	public var rows: [ListRow] { items.compactMap(\.row) }
	public init(route: Route, title: String, empty: String, error: String? = nil, items: [ListItem] = []) {
		self.route = route; self.title = title; self.empty = empty; self.error = error; self.items = items
	}
}

/// What a person has opened. Everything starts closed, as in Purist.
public struct OpenState: Hashable, Sendable {
	public var tasks: Set<TaskID> = []
	/// Projects due in Upcoming whose tasks are listed.
	public var projects: Set<String> = []
	public init() {}
}

extension Snapshot {
	/// Lays out a view for display. Which rows there are, and their order, is Purist's; this only opens triangles.
	public func content(_ route: Route, open: OpenState, ids: TaskTracker) -> ListContent {
		guard let view = view(route) else {
			return ListContent(route: route, title: Self.goneTitle(route), empty: "This is no longer in Purist.")
		}
		let waiting = Set(waiting)
		var items: [ListItem] = []

		func add(_ key: String, section: String, above: [TaskID], depth: Int, dimmed: Bool, source: String?, crumb: String?) {
			guard let task = tasks[key], let id = ids.id(key), !above.contains(id) else { return }
			let chain = above + [id]
			let isOpen = open.tasks.contains(id) && (!task.kids.isEmpty || !task.notes.isEmpty)
			items.append(.row(ListRow(id: RowID(section: section, chain: chain), task: task, depth: depth, dimmed: dimmed, source: source, crumb: crumb, open: isOpen)))
			guard isOpen else { return }
			for kid in task.kids {
				add(kid, section: section, above: chain, depth: depth + 1, dimmed: dimmed || waiting.contains(kid), source: nil, crumb: nil)
			}
		}
		for section in view.sections {
			if !section.title.isEmpty { items.append(.header(section: section.key, title: section.title)) }
			for path in section.projects {
				guard let project = project(path) else { continue }
				let isOpen = open.projects.contains(path)
				items.append(.dueProject(DueProject(section: section.key, project: project, open: isOpen, late: (project.due ?? today) < today)))
				guard isOpen else { continue }
				for row in self.view(.project(path))?.sections.first(where: { $0.key == "own" })?.rows ?? [] {
					add(row.task, section: "\(section.key)|\(path)", above: [], depth: row.depth, dimmed: row.dimmed, source: nil, crumb: row.crumb)
				}
			}
			for row in section.rows {
				add(row.task, section: section.key, above: [], depth: row.depth, dimmed: row.dimmed, source: row.source, crumb: row.crumb)
			}
			if !section.title.isEmpty, section.rows.isEmpty, section.projects.isEmpty { items.append(.nothing(section: section.key)) }
		}
		return ListContent(route: route, title: view.title, empty: view.empty, error: view.error, items: items)
	}

	private static func goneTitle(_ route: Route) -> String {
		switch route {
		case .project(let path): ((path as NSString).lastPathComponent as NSString).deletingPathExtension
		case .perspective: "Perspective"
		case .tag(let tag): tag
		case .inbox: "Inbox"
		case .upcoming: "Upcoming"
		}
	}
}
