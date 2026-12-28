import Foundation

/// The sidebar as a tree. What is listed, its order and its markers all come from Purist.
public struct SidebarItem: Hashable, Sendable, Identifiable {
	public enum ID: Hashable, Sendable {
		case route(Route)
		/// The same place, listed again under Favorites.
		case favorite(Route)
		case heading(String)
		case area(String?)
		/// A project being named.
		case draft

		/// For remembering what is folded away.
		public var saved: String {
			switch self {
			case .route(let r): "route:\(r)"
			case .favorite(let r): "favorite:\(r)"
			case .heading(let h): "heading:\(h)"
			case .area(let a): "area:\(a ?? "")"
			case .draft: "draft"
			}
		}
	}
	public var id: ID
	public var title: String
	/// A Lucide icon name, as Purist stores it.
	public var icon: String?
	public var count = 0
	public var overdue = 0
	public var dueToday = 0
	public var project: ProjectRow?
	public var help: String?
	public var children: [SidebarItem] = []

	/// A project being named.
	public static let draft = SidebarItem(id: .draft, title: "")

	public var route: Route? {
		switch id {
		case .route(let r), .favorite(let r): r
		default: nil
		}
	}
}

extension Snapshot {
	public var sidebar: [SidebarItem] {
		var out = [
			SidebarItem(id: .route(.inbox), title: "Inbox", icon: "inbox", count: counts.inbox),
			SidebarItem(id: .route(.upcoming), title: "Upcoming", icon: "calendar-days", overdue: counts.overdue, dueToday: counts.today),
		]
		if !favorites.isEmpty {
			out.append(SidebarItem(id: .heading("favorites"), title: "Favorites", children: favorites.map {
				SidebarItem(id: .favorite($0.favorite.route), title: $0.name, icon: $0.icon, count: $0.count)
			}))
		}
		out.append(SidebarItem(id: .heading("perspectives"), title: "Perspectives", children: perspectives.map {
			SidebarItem(id: .route(.perspective($0.id)), title: $0.name, icon: $0.icon)
		}))
		if !tags.isEmpty {
			out.append(SidebarItem(id: .heading("tags"), title: "Tags", children: tags.map {
				SidebarItem(id: .route(.tag($0.tag)), title: $0.name, icon: "tag", count: $0.count)
			}))
		}
		let byPath = Dictionary(projects.map { ($0.path, $0) }) { a, _ in a }
		out.append(SidebarItem(id: .heading("projects"), title: "Projects", children: projectGroups.map { group in
			var rows = group.rows[...]
			return SidebarItem(id: .area(group.area), title: group.area ?? "No area", children: Self.nest(&rows, depth: 0, byPath))
		}))
		return out
	}

	private static func nest(_ rows: inout ArraySlice<ProjectRow>, depth: Int, _ projects: [String: Project]) -> [SidebarItem] {
		var out: [SidebarItem] = []
		while let row = rows.first, row.depth >= depth {
			rows.removeFirst()
			let project = projects[row.path]
			var item = SidebarItem(id: .route(.project(row.path)), title: project?.name ?? row.path, project: row, help: project?.due.map { "Due \($0)" })
			item.children = nest(&rows, depth: row.depth + 1, projects)
			out.append(item)
		}
		return out
	}
}

extension Array where Element == SidebarItem {
	/// Every item, in the order listed.
	public var flattened: [SidebarItem] { flatMap { [$0] + $0.children.flattened } }
}
