import Foundation

// What Purist's `snapshot` and `status` return. Purist owns every rule: these are read, never worked out here.

/// Names a task line for a write, exactly as Purist gave it.
public struct TaskRef: Codable, Hashable, Sendable {
	public var path: String
	public var line: Int
	public var raw: String
	public var fileCopies: Int
	public var vaultCopies: Int
	public var key: String { "\(path):\(line)" }

	public init(path: String, line: Int, raw: String, fileCopies: Int = 1, vaultCopies: Int = 1) {
		self.path = path; self.line = line; self.raw = raw
		self.fileCopies = fileCopies; self.vaultCopies = vaultCopies
	}
	public var json: JSONValue {
		["path": .string(path), "line": .number(Double(line)), "raw": .string(raw),
		 "fileCopies": .number(Double(fileCopies)), "vaultCopies": .number(Double(vaultCopies))]
	}
}

public enum Priority: String, Codable, CaseIterable, Sendable {
	case highest, high, medium, none, low, lowest
	public var title: String { self == .none ? "None" : rawValue.capitalized }
}

public struct TextPart: Codable, Hashable, Sendable {
	public enum Kind: String, Codable, Sendable { case text, tag, link, url }
	public var kind: Kind
	public var value: String
	public var target: String?
	public init(kind: Kind, value: String, target: String? = nil) { self.kind = kind; self.value = value; self.target = target }
}

public struct NoteLine: Codable, Hashable, Sendable {
	public var line: Int
	public var depth: Int
	public var text: String
	public var parts: [TextPart]?
}

public struct TaskChild: Codable, Hashable, Sendable {
	public var kind: String
	public var line: Int
	public var depth: Int
	public var task: String?
	public var text: String?
}

public struct PuristTask: Codable, Hashable, Sendable {
	public var ref: TaskRef
	public var text: String
	public var status: String
	public var due: String?
	public var start: String?
	public var scheduled: String?
	public var priority: Priority
	public var recurrence: String?
	public var tags: [String]
	public var blocked: Bool
	public var parent: String?
	public var effectiveDue: String?
	public var effectiveStart: String?
	public var dueConflict: Bool
	public var children: [TaskChild]
	public var kids: [String]
	public var notes: [NoteLine]
	public var parts: [TextPart]?

	public var key: String { ref.key }
	/// The notes as the text `tasks.edit` takes: one line each, a tab for each level.
	public var notesText: String {
		notes.map { String(repeating: "\t", count: $0.depth) + $0.text }.joined(separator: "\n")
	}
}

public enum ProjectKind: String, Codable, Sendable { case live, onHold, someday, other }

public struct Project: Codable, Hashable, Sendable {
	public var path: String
	public var name: String
	public var status: String
	public var area: String?
	public var parentPath: String?
	public var sequential: Bool
	public var ongoing: Bool
	public var start: String?
	public var due: String?
	public var order: Double?
	public var live: Bool
	public var kind: ProjectKind
	/// Missing from the project a write returns.
	public var openTasks: Int?
}

public enum Urgency: String, Codable, Sendable { case late, soon }

public struct ProjectRow: Codable, Hashable, Sendable {
	public var path: String
	public var depth: Int
	public var onHold: Bool
	public var stalled: Bool
	public var urgency: Urgency?
	public var notStarted: Bool
}

public struct ProjectGroup: Codable, Hashable, Sendable {
	public var area: String?
	public var rows: [ProjectRow]
}

public struct ViewRow: Codable, Hashable, Sendable {
	public var task: String
	public var depth: Int
	public var dimmed: Bool
	public var source: String?
	public var crumb: String?
	public var subtasks: Int
}

public struct ViewSection: Codable, Hashable, Sendable {
	public var key: String
	public var title: String
	/// Projects due in this section (Upcoming only).
	public var projects: [String]
	public var rows: [ViewRow]
}

public struct ViewContent: Codable, Hashable, Sendable {
	public var title: String
	public var empty: String
	public var error: String?
	public var sections: [ViewSection]
}

public struct Views: Codable, Hashable, Sendable {
	public var inbox: ViewContent
	public var upcoming: ViewContent
	public var perspectives: [String: ViewContent]
	public var projects: [String: ViewContent]
	public var otherProjects: [String: ViewContent]
	public var tags: [String: ViewContent]
}

public struct Perspective: Codable, Hashable, Sendable {
	public var id: String
	public var name: String
	public var icon: String
	public var query: String
	public var groupBy: String
	public var onlyAvailable: Bool
	public var revision: String
}

public enum Favorite: Codable, Hashable, Sendable {
	case project(path: String)
	case tag(String)
	case perspective(id: String)

	private enum Keys: String, CodingKey { case type, path, tag, id }
	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: Keys.self)
		switch try c.decode(String.self, forKey: .type) {
		case "project": self = .project(path: try c.decode(String.self, forKey: .path))
		case "tag": self = .tag(try c.decode(String.self, forKey: .tag))
		case "perspective": self = .perspective(id: try c.decode(String.self, forKey: .id))
		case let other: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown favorite \(other)")
		}
	}
	public func encode(to encoder: Encoder) throws {
		var c = encoder.container(keyedBy: Keys.self)
		switch self {
		case .project(let path): try c.encode("project", forKey: .type); try c.encode(path, forKey: .path)
		case .tag(let tag): try c.encode("tag", forKey: .type); try c.encode(tag, forKey: .tag)
		case .perspective(let id): try c.encode("perspective", forKey: .type); try c.encode(id, forKey: .id)
		}
	}
	public var route: Route {
		switch self {
		case .project(let path): .project(path)
		case .tag(let tag): .tag(tag)
		case .perspective(let id): .perspective(id)
		}
	}
}

public struct FavoriteEntry: Codable, Hashable, Sendable {
	public var favorite: Favorite
	public var name: String
	public var icon: String
	public var count: Int
}

public struct Counts: Codable, Hashable, Sendable {
	public var inbox: Int
	public var overdue: Int
	public var today: Int
}

public struct TagEntry: Codable, Hashable, Sendable {
	public var tag: String
	public var name: String
	public var count: Int
}

public struct ProjectOptions: Codable, Hashable, Sendable {
	public var statuses: [String]
	public var areas: [String]
	public var canCreate: Bool
	/// Why projects can't be created, or nil.
	public var problem: String?
}

/// The settings Purist works by, with its defaults filled in.
public struct PuristSettings: Codable, Hashable, Sendable {
	public var projectsFolder: String
	public var inboxFile: String
	public var excludedFolders: [String]
	public var actionsHeading: String
	public var notesHeading: String
	public var properties: [String: String]
	public var activeStatus: String
	public var onHoldStatus: String
	public var ongoingStatus: String
	public var somedayStatuses: [String]
	public var tagsParent: String
	public var confirmSubtasks: Bool
	public var showOnStartDay: Bool
	public var newProjectChoice: String
	public var projectTemplateAcceptsAnswers: Bool
}

public struct Snapshot: Codable, Hashable, Sendable {
	public var schema: Int
	public var today: String
	public var tasks: [String: PuristTask]
	public var projects: [Project]
	public var projectGroups: [ProjectGroup]
	public var views: Views
	public var perspectives: [Perspective]
	public var favorites: [FavoriteEntry]
	public var counts: Counts
	public var tags: [TagEntry]
	/// Every tag under the tag parent, used on an open task or not.
	public var knownTags: [String]
	/// Tasks that start later. Under an open parent they are dimmed.
	public var waiting: [String]
	public var projectOptions: ProjectOptions
	public var settings: PuristSettings

	public func project(_ path: String) -> Project? { projects.first { $0.path == path } }
	/// The note a link names, without its heading.
	public static func note(_ target: String) -> String { target.split(separator: "#", omittingEmptySubsequences: false)[0].trimmingCharacters(in: .whitespaces) }
	public func project(linkedTo target: String) -> Project? {
		let name = Self.note(target)
		return projects.first { $0.path == name || $0.path == "\(name).md" || $0.name == name }
	}
}

public struct PuristStatus: Codable, Hashable, Sendable {
	public struct Plugin: Codable, Hashable, Sendable {
		public var version: String
		/// Missing before the version this app needs.
		public var methods: [String]?
	}
	public struct Tasks: Codable, Hashable, Sendable {
		public var version: String?
		public var ok: Bool
		public var problem: String?
	}
	public var purist: Plugin
	public var tasks: Tasks
	public var indexing: Bool
	public var today: String
}

/// What the main window can show.
public enum Route: Hashable, Codable, Sendable {
	case inbox
	case upcoming
	case perspective(String)
	case tag(String)
	case project(String)
}

extension Snapshot {
	public func view(_ route: Route) -> ViewContent? {
		switch route {
		case .inbox: views.inbox
		case .upcoming: views.upcoming
		case .perspective(let id): views.perspectives[id]
		case .tag(let tag): views.tags[tag] ?? views.tags.first { $0.key.lowercased() == tag.lowercased() }?.value
		case .project(let path): views.projects[path] ?? views.otherProjects[path]
		}
	}
}
