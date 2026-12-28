#if DEV
import AppKit
import PuristCore

/// Lays every view out in a real window that is never shown, and writes down what its rows say. For
/// scripts/compare-views.mjs, which checks it against what Purist shows in Obsidian.
///   "Purist Dev" --dump <file.json> [--pictures <folder>]
@MainActor
enum DumpMode {
	static func value(_ flag: String) -> String? {
		let a = CommandLine.arguments
		return a.firstIndex(of: flag).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil }
	}

	static func runIfAsked() -> Bool {
		guard let file = value("--dump") else { return false }
		NSApp.setActivationPolicy(.prohibited)
		Task {
			let store = AppModel.shared.store
			await store.refresh()
			guard store.reach == .ok, let snapshot = store.snapshot else {
				FileHandle.standardError.write(Data("\(store.reach)\n".utf8))
				exit(1)
			}
			let c = MainWindowController()
			var views: [String: Any] = [:]
			var routes: [(String, Route)] = [("inbox", .inbox), ("upcoming", .upcoming)]
			routes += snapshot.perspectives.map { ("perspective:\($0.id)", .perspective($0.id)) }
			routes += snapshot.projects.map { ("project:\($0.path)", .project($0.path)) }
			routes += snapshot.tags.map { ("tag:\($0.tag)", .tag($0.tag)) }
			for open in [false, true] {
				if open { c.openEverything() }
				for (name, route) in routes {
					c.go(route)
					c.window?.contentView?.layoutSubtreeIfNeeded()
					views["\(open ? "open" : "closed")|\(name)"] = describe(c)
					if let folder = value("--pictures"), open || name == "inbox" { picture(c, "\(folder)/\(name.replacingOccurrences(of: "/", with: "_"))\(open ? "" : "-closed").png") }
				}
			}
			let sidebar = snapshot.sidebar.flattened.map { i -> [String: Any] in
				["title": i.title, "count": i.count, "overdue": i.overdue, "today": i.dueToday, "depth": i.project?.depth ?? 0, "onHold": i.project?.onHold ?? false,
				 "stalled": i.project?.stalled ?? false, "urgency": i.project?.urgency?.rawValue ?? "", "notStarted": i.project?.notStarted ?? false]
			}
			let data = try! JSONSerialization.data(withJSONObject: ["views": views, "sidebar": sidebar], options: [.sortedKeys, .prettyPrinted])
			try! data.write(to: URL(fileURLWithPath: file))
			exit(0)
		}
		return true
	}

	private static func describe(_ c: MainWindowController) -> [String: Any] {
		let content = c.list.content
		let rows = content.items.enumerated().map { i, item -> [String: Any] in
			switch item {
			case .header(_, let title): return ["kind": "header", "title": title]
			case .nothing, .draft: return ["kind": "nothing"]
			case .dueProject(let d): return ["kind": "project", "path": d.project.path, "count": d.project.openTasks ?? 0, "late": d.late]
			case .row(let r):
				// From the cell itself, so it is what a person would see.
				let cell = c.list.table.view(atColumn: 0, row: i, makeIfNecessary: true) as! TaskCell
				return cell.dump.merging(["kind": "task", "key": r.task.key, "under": r.id.section.contains("|") ? String(r.id.section.split(separator: "|", maxSplits: 1)[1]) : "", "depth": r.depth, "dimmed": r.dimmed]) { a, _ in a }
			}
		}
		return ["title": c.window?.title ?? "", "error": content.error ?? "", "rows": rows]
	}

	private static func picture(_ c: MainWindowController, _ file: String) {
		guard let view = c.window?.contentView?.superview else { return }
		view.layoutSubtreeIfNeeded()
		guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
		view.cacheDisplay(in: view.bounds, to: bitmap)
		try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
	}
}
#endif
