import Foundation

// What both apps show and ask, so they say the same things.

/// Purist names icons after the Lucide set. These are the closest system symbols.
public enum Symbols {
	private static let map = [
		"inbox": "tray", "calendar-days": "calendar", "calendar": "calendar", "calendar-clock": "calendar.badge.clock", "calendar-check": "calendar.badge.checkmark",
		"layers": "square.3.layers.3d", "star": "star", "flag": "flag", "clock": "clock", "timer": "timer", "hourglass": "hourglass", "alarm-clock": "alarm", "tag": "tag",
		"folder": "folder", "house": "house", "home": "house", "shopping-bag": "bag", "shopping-cart": "cart", "briefcase": "briefcase", "phone": "phone", "mail": "envelope",
		"user": "person", "users": "person.2", "heart": "heart", "zap": "bolt", "sun": "sun.max", "moon": "moon", "coffee": "cup.and.saucer", "book": "book", "book-open": "book",
		"music": "music.note", "video": "video", "camera": "camera", "car": "car", "plane": "airplane", "map-pin": "mappin", "check": "checkmark", "check-circle": "checkmark.circle",
		"circle": "circle", "list": "list.bullet", "list-todo": "checklist", "target": "target", "lightbulb": "lightbulb", "laptop": "laptopcomputer", "monitor": "display",
		"dumbbell": "dumbbell", "wrench": "wrench", "hammer": "hammer", "dollar-sign": "dollarsign", "gift": "gift", "bell": "bell", "bookmark": "bookmark", "eye": "eye",
		"pause": "pause", "play": "play", "rocket": "paperplane", "search": "magnifyingglass", "archive": "archivebox", "file-text": "doc.text", "message-circle": "message",
		"globe": "globe", "leaf": "leaf", "smile": "face.smiling", "brain": "brain", "graduation-cap": "graduationcap", "pencil": "pencil", "palette": "paintpalette",
	]
	/// The name to try for a Lucide icon. It may not exist: then use `fallback`.
	public static func name(lucide: String) -> String {
		map[lucide] ?? map[lucide.replacingOccurrences(of: "lucide-", with: "")] ?? lucide.replacingOccurrences(of: "-", with: ".")
	}
	public static let fallback = "square.3.layers.3d"
}

extension Detail.Icon {
	public var symbol: String {
		switch self {
		case .due: "calendar"
		case .inheritedDue: "calendar.badge.clock"
		case .conflict: "exclamationmark.triangle.fill"
		case .start: "airplane.departure"
		case .scheduled: "hourglass"
		case .recurrence: "repeat"
		case .blocked: "lock.fill"
		case .flag: "flag.fill"
		case .crumb: "arrow.turn.left.up"
		}
	}
}

/// What can be done with the task in Process Inbox.
public enum ProcessAction: String, CaseIterable, Sendable {
	case move, edit, newProject, addToNewProject, skip, complete, cancel, delete
	public var title: String {
		switch self {
		case .move: "Move"
		case .edit: "Edit Details"
		case .newProject: "Turn into Project…"
		case .addToNewProject: "Add to New Project…"
		case .skip: "Skip"
		case .complete: "Complete"
		case .cancel: "Cancel Task"
		case .delete: "Delete"
		}
	}
}

/// Something to ask before a change that takes more with it than it seems to.
public struct Question: Hashable, Sendable {
	public var title: String
	public var text: String
	public var button: String
	public var destructive = false
	public init(title: String, text: String, button: String, destructive: Bool = false) { self.title = title; self.text = text; self.button = button; self.destructive = destructive }

	public static func deleting(_ p: Perspective) -> Question {
		Question(title: "Delete the perspective “\(p.name)”?", text: "This can’t be undone. No tasks are deleted.", button: "Delete", destructive: true)
	}
	public static func dependents(_ titles: [String]) -> Question {
		Question(title: "Other tasks depend on this one", text: "\(titles.map { "“\($0)”" }.joined(separator: ", ")) \(titles.count == 1 ? "is" : "are") waiting for it. Turning it into a project removes its line, so that link will point at nothing.", button: "Continue")
	}
}

extension Actions {
	private func name(_ roots: [TaskID]) -> String { roots.count == 1 ? "“\(task(roots[0])?.text ?? "")”" : "\(roots.count) tasks" }

	/// When open subtasks would go too, unless Purist's own setting says not to ask.
	public func questionBeforeClosing(_ ids: [TaskID], _ verb: String) -> Question? {
		let under = under(ids), roots = roots(ids)
		guard under > 0, confirmsSubtasks else { return nil }
		return Question(title: "\(verb) \(name(roots)) and \(under) subtask\(under == 1 ? "" : "s")?", text: "The subtasks under \(roots.count == 1 ? "it" : "them") go too. You can undo this.", button: verb)
	}
	public func questionBeforeDeleting(_ ids: [TaskID]) -> Question? {
		let more = linesUnder(ids), roots = roots(ids)
		guard more > 0 else { return nil }
		return Question(title: "Delete \(name(roots))?", text: "\(more) subtask\(more == 1 ? "" : "s") or note\(more == 1 ? "" : "s") under \(roots.count == 1 ? "it" : "them") will be deleted too. You can undo this.", button: "Delete", destructive: true)
	}
}

/// Somewhere to jump to.
public struct JumpPlace: Hashable, Sendable {
	public var title: String
	public var label: String
	public var dimmed: Bool
	public var route: Route
}

extension Snapshot {
	/// The Inbox, Upcoming, perspectives and tags with every word that was typed, then projects.
	public func jump(_ typed: String) -> [JumpPlace] {
		let words = typed.split(separator: " ")
		let others = ([("Inbox", "", Route.inbox), ("Upcoming", "", .upcoming)] + perspectives.map { ($0.name, "Perspective", .perspective($0.id)) } + tags.map { ($0.name, "Tag", .tag($0.tag)) })
			.filter { o in words.allSatisfy { o.0.localizedCaseInsensitiveContains($0) } }.map { JumpPlace(title: $0.0, label: $0.1, dimmed: false, route: $0.2) }
		return others + PlaceSearch.matches(typed, projects: projects).compactMap { p in
			guard case .project(let path, let name) = p.destination else { return nil }
			return JumpPlace(title: name, label: p.label.isEmpty ? "Project" : p.label, dimmed: p.dimmed, route: .project(path))
		}
	}
	/// Open tasks with every word that was typed, by title.
	public func tasks(matching typed: String, limit: Int = 100) -> [PuristTask] {
		let words = typed.split(separator: " ")
		guard !words.isEmpty else { return [] }
		return Array(tasks.values.filter { t in words.allSatisfy { t.text.localizedCaseInsensitiveContains($0) } }
			.sorted { a, b in
				let order = a.text.localizedStandardCompare(b.text)
				return order == .orderedSame ? a.key < b.key : order == .orderedAscending
			}
			.prefix(limit))
	}
	/// What the note a task is in is called.
	public func placeName(_ path: String) -> String {
		path == settings.inboxFile ? "Inbox" : project(path)?.name ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
	}
	/// The list a task's note has, or nil when Purist has none for it.
	public func route(ofNote path: String) -> Route? {
		path == settings.inboxFile ? .inbox : project(path) != nil ? .project(path) : nil
	}
	/// Projects a task can go to, the one it links to first when nothing is typed.
	public func places(_ typed: String, linkedFrom task: PuristTask? = nil) -> [Place] {
		var places = PlaceSearch.matches(typed, projects: projects, someday: false)
		if typed.isEmpty, let linked = (task?.parts ?? []).lazy.filter({ $0.kind == .link }).compactMap({ project(linkedTo: $0.target ?? "") }).first,
			let i = places.firstIndex(where: { if case .project(linked.path, _) = $0.destination { return true }; return false }) { places.insert(places.remove(at: i), at: 0) }
		return places
	}
}

extension ListContent {
	/// Where putting a task at a row would move it, or nil where the order is not the note's own.
	public func spot(at row: Int, on: Bool, inbox: String) -> Spot? {
		let note: String
		switch route {
		case .inbox: note = inbox
		case .project(let path): note = path
		default: return nil
		}
		func own(_ i: Int) -> ListRow? {
			guard items.indices.contains(i), let r = items[i].row, r.task.ref.path == note, r.standing == .listed else { return nil }
			return r
		}
		if on { return own(row).map { .under($0.id.task) } }
		if let next = own(row) { return .before(next.id.task) }
		// Below the last one: after it, at the outermost level.
		guard let last = own(row - 1) else { return nil }
		return .after(last.id.chain[0])
	}
	/// Puts a row to type a task in beside one, or at the end of the list. Says where the task will go.
	public mutating func insertDraft(beside row: RowID?, above: Bool) -> (row: NewRow, spot: Spot) {
		items.removeAll { if case .draft = $0 { return true }; return false }
		let new: NewRow, at: Int, spot: Spot
		if let i = items.firstIndex(where: { $0.row != nil && $0.row?.id == row }), let r = items[i].row {
			new = NewRow(section: r.id.section, above: Array(r.id.chain.dropLast()), depth: r.depth)
			var end = i + 1
			while end < items.count, let n = items[end].row, n.id.section == r.id.section, n.id.chain.starts(with: r.id.chain) { end += 1 }
			at = above ? i : end
			spot = above ? .before(r.id.task) : .after(r.id.task)
		} else {
			// Nothing selected: this project, or the Inbox.
			var section = items.last?.section ?? "new", end = items.count
			if case .project(let path) = route {
				spot = .project(path)
				if let last = items.lastIndex(where: { $0.row?.task.ref.path == path }) { section = items[last].section; end = last + 1 }
			} else {
				spot = .inbox
				if route != .inbox { section = "new" }
			}
			new = NewRow(section: section, above: [], depth: 0)
			at = end
		}
		items.insert(.draft(new), at: min(at, items.count))
		return (new, spot)
	}
}

extension Store {
	/// What is wrong with the lists, or nil.
	public var notice: String? {
		guard snapshot != nil else { return nil }
		let time = readAt.map { at in
			let day = Day.today(at) == Day.today() ? "" : "\(Day.relative(Day.today(at), today: Day.today())) at "
			return "\(day)\(at.formatted(date: .omitted, time: .shortened))"
		} ?? "earlier"
		if let problem = reach.problem { return "\(problem) Showing the lists as of \(time)." }
		return isOutOfDate() ? "These lists are from \(time), so days like “Today” are out of date." : nil
	}
}

extension Snapshot {
	/// Where a project that is no longer at `path` went, if that can be told. `self` is the newer snapshot.
	public func renamed(_ path: String, from old: Snapshot, name: String) -> String? {
		guard project(path) == nil else { return nil }
		// Moved: the same name in another folder. Not one that was there all along beside it.
		let same = projects.filter { $0.name == name && (old.project(path) == nil || old.project($0.path) == nil) }
		if same.count == 1 { return same[0].path }
		// Renamed: one project went and one came, and nothing else about it changed.
		guard let was = old.project(path) else { return nil }
		let before = Set(old.projects.map(\.path)), after = Set(projects.map(\.path))
		let came = projects.filter { !before.contains($0.path) }
		guard before.subtracting(after).count == 1, came.count == 1 else { return nil }
		let now = came[0]
		return now.status == was.status && now.area == was.area && now.start == was.start && now.due == was.due && now.sequential == was.sequential && now.parentPath == was.parentPath ? now.path : nil
	}
}
