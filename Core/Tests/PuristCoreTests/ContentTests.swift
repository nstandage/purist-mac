import Foundation
import Testing
@testable import PuristCore

func makeTask(_ path: String, _ line: Int, _ text: String, raw: String? = nil, kids: [String] = [], notes: [String] = [], parent: String? = nil, due: String? = nil) -> PuristTask {
	PuristTask(
		ref: TaskRef(path: path, line: line, raw: raw ?? "- [ ] #task \(text)"), text: text, status: "TODO", due: due, start: nil, scheduled: nil, priority: .none,
		recurrence: nil, tags: [], blocked: false, parent: parent, effectiveDue: due, effectiveStart: nil, dueConflict: false, children: [], kids: kids,
		notes: notes.enumerated().map { NoteLine(line: line + 1 + $0.offset, depth: 0, text: $0.element, parts: nil) }, parts: nil)
}
func makeProject(_ name: String, status: String = "active", area: String? = "Home", parent: String? = nil, kind: ProjectKind = .live, due: String? = nil) -> Project {
	Project(path: "P/\(name).md", name: name, status: status, area: area, parentPath: parent.map { "P/\($0).md" }, sequential: false, ongoing: false,
		start: nil, due: due, order: nil, live: kind == .live || kind == .onHold, kind: kind, openTasks: 0)
}
func makeSection(_ key: String, _ title: String, projects: [String] = [], _ tasks: [String]) -> ViewSection {
	ViewSection(key: key, title: title, projects: projects, rows: tasks.map { ViewRow(task: $0, depth: 0, dimmed: false, source: nil, crumb: nil, subtasks: 0) })
}
func makeView(_ title: String, _ sections: [ViewSection]) -> ViewContent { ViewContent(title: title, empty: "Empty.", error: nil, sections: sections) }

func makeSnapshot(tasks: [PuristTask] = [], projects: [Project] = [], inbox: [ViewSection] = [], upcoming: [ViewSection] = [], projectViews: [String: ViewContent] = [:], waiting: [String] = []) -> Snapshot {
	Snapshot(
		schema: 1, today: "2026-12-28", tasks: Dictionary(uniqueKeysWithValues: tasks.map { ($0.key, $0) }), projects: projects, projectGroups: [],
		views: Views(inbox: makeView("Inbox", inbox), upcoming: makeView("Upcoming", upcoming), perspectives: [:], projects: projectViews, otherProjects: [:], tags: [:]),
		perspectives: [], favorites: [], counts: Counts(inbox: 0, overdue: 0, today: 0), tags: [], knownTags: ["#context/waiting", "#context/errand"], waiting: waiting,
		projectOptions: ProjectOptions(statuses: ["active", "on-hold"], areas: ["Home"], canCreate: true, problem: nil),
		settings: PuristSettings(
			projectsFolder: "P", inboxFile: "Inbox.md", excludedFolders: [], actionsHeading: "## Actions", notesHeading: "## Notes", properties: [:], activeStatus: "active",
			onHoldStatus: "on-hold", ongoingStatus: "ongoing", somedayStatuses: ["someday"], tagsParent: "context", confirmSubtasks: true, showOnStartDay: false,
			newProjectChoice: "x", projectTemplateAcceptsAnswers: true))
}
func byKey(_ tasks: PuristTask...) -> [String: PuristTask] { Dictionary(uniqueKeysWithValues: tasks.map { ($0.key, $0) }) }

@Suite struct TrackerTests {
	@Test func followsTasksWhenLinesMove() {
		var t = TaskTracker()
		t.update(to: byKey(makeTask("a", 1, "one"), makeTask("a", 2, "two"), makeTask("a", 3, "three")))
		let one = t.id("a:1"), two = t.id("a:2"), three = t.id("a:3")
		// A line added on top, and "two" gone.
		t.update(to: byKey(makeTask("a", 1, "new"), makeTask("a", 2, "one"), makeTask("a", 3, "three")))
		#expect(t.id("a:2") == one && t.id("a:3") == three)
		#expect(![one, two, three].contains(t.id("a:1")))
	}
	@Test func followsAnEditedTask() {
		var t = TaskTracker()
		t.update(to: byKey(makeTask("a", 1, "one"), makeTask("a", 2, "two")))
		let one = t.id("a:1"), two = t.id("a:2")
		t.update(to: byKey(makeTask("a", 1, "ONE"), makeTask("a", 2, "two", raw: "- [ ] #task two 📅 2027-01-01")))
		#expect(t.id("a:1") == one && t.id("a:2") == two)
	}
	@Test func aNewTaskNeverTakesOverAFinishedOne() {
		var t = TaskTracker()
		t.update(to: byKey(makeTask("a", 1, "one"), makeTask("a", 2, "two")))
		let one = t.id("a:1")
		t.update(to: byKey(makeTask("a", 2, "two"), makeTask("a", 3, "x"), makeTask("a", 1, "y")))
		#expect(t.id("a:1") != one && t.id("a:3") != one)
	}
	@Test func twinsStayInOrder() {
		var t = TaskTracker()
		t.update(to: byKey(makeTask("a", 1, "x"), makeTask("a", 5, "x")))
		let first = t.id("a:1"), second = t.id("a:5")
		t.update(to: byKey(makeTask("a", 2, "x"), makeTask("a", 6, "x")))
		#expect(t.id("a:2") == first && t.id("a:6") == second)
	}
	@Test func followsAMoveAndWhatAWriteSaid() {
		var t = TaskTracker()
		t.update(to: byKey(makeTask("a", 1, "one"), makeTask("a", 2, "two")))
		let one = t.id("a:1"), two = t.id("a:2")
		t.update(to: byKey(makeTask("b", 7, "one"), makeTask("a", 1, "completely different")), known: ["a:2": "a:1"])
		#expect(t.id("b:7") == one && t.id("a:1") == two)
	}
}

@Suite struct ContentTests {
	let parent = makeTask("a", 1, "parent", kids: ["a:2"], notes: ["n"])
	let child = makeTask("a", 2, "child", kids: ["a:3"], parent: "a:1")
	let deep = makeTask("a", 3, "deep", parent: "a:2")

	func lay(_ s: Snapshot, _ route: Route, open: [String] = [], projects: Set<String> = []) -> [ListItem] {
		var t = TaskTracker()
		t.update(to: s.tasks)
		var o = OpenState()
		o.tasks = Set(open.compactMap { t.id($0) })
		o.projects = projects
		return s.content(route, open: o, ids: t).items
	}

	@Test func trianglesOpenOneLevelAtATime() {
		let s = makeSnapshot(tasks: [parent, child, deep], inbox: [makeSection("inbox", "", ["a:1"])], waiting: ["a:2"])
		#expect(lay(s, .inbox).compactMap(\.row?.task.text) == ["parent"])
		#expect(lay(s, .inbox, open: ["a:1"]).compactMap(\.row?.task.text) == ["parent", "child"])
		let all = lay(s, .inbox, open: ["a:1", "a:2", "a:3"]).compactMap(\.row)
		#expect(all.map(\.depth) == [0, 1, 2])
		// What waits is dimmed, with everything under it.
		#expect(all.map(\.dimmed) == [false, true, true])
		#expect(all.map(\.open) == [true, true, false])
	}
	@Test func dueProjectsListTheirTasks() {
		let car = makeProject("Car", due: "2026-12-20")
		let s = makeSnapshot(
			tasks: [parent, child, deep], projects: [car], upcoming: [makeSection("overdue", "Overdue", projects: [car.path], []), makeSection("2026-12-28", "Today", [])],
			projectViews: [car.path: makeView("Car", [makeSection("own", "", ["a:1"]), makeSection("linked", "Linked from elsewhere", ["a:3"])])])
		#expect(lay(s, .upcoming).count == 4)
		let open = lay(s, .upcoming, projects: [car.path])
		#expect(open.compactMap(\.row?.task.text) == ["parent"])
		guard case .dueProject(let due) = open[1] else { Issue.record("no project"); return }
		#expect(due.late && due.open)
		#expect(open.last == .nothing(section: "2026-12-28"))
	}
	@Test func aViewThatIsGoneSaysSo() {
		#expect(makeSnapshot().content(.project("P/Gone.md"), open: OpenState(), ids: TaskTracker()).title == "Gone")
	}
}

@Suite struct DayTests {
	@Test func countsAcrossMonthsAndYears() {
		#expect(Day.adding(4, to: "2026-12-28") == "2027-01-01")
		#expect(Day.adding(-1, to: "2028-03-01") == "2028-02-29")
		#expect(Day.date("2026-02-30") == nil && Day.date("2026-1-3") == nil)
	}
	@Test func readsAsADate() {
		let us = Locale(identifier: "en_US")
		#expect(Day.relative("2026-12-29", today: "2026-12-28", locale: us) == "Tomorrow")
		#expect(Day.relative("2026-12-31", today: "2026-12-28", locale: us) == "Dec 31")
		#expect(Day.relative("2027-01-02", today: "2026-12-28", locale: us) == "Jan 2, 2027")
	}
}

@Suite struct FileTests {
	@Test func onlyNotesAndPuristSettingsMatter() {
		let m: (String) -> Bool = { VaultWatcher.matters("/v/" + $0, vault: "/v") }
		#expect(m("P/Car.md") && m("P") && m(".obsidian/plugins/purist/data.json"))
		#expect(!m(".obsidian/workspace.json") && !m(".trash/x.md") && !m("a.png"))
	}
	@Test func theCacheIsPrivateAndForOneVault() throws {
		let file = temporaryFolder().appendingPathComponent("sub/snapshot.json"), cache = SnapshotCache(file: file)
		#expect(cache.load(vault: "/v") == nil)
		try cache.save(.init(readAt: Date(), vault: "/v", snapshot: makeSnapshot()))
		#expect(cache.load(vault: "/v")?.snapshot == makeSnapshot())
		#expect(cache.load(vault: "/other") == nil)
		#expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
	}
	@Test @MainActor func theStoreReadsKeepsAndReports() async throws {
		let fake = FakeObsidian(), folder = temporaryFolder(), cache = SnapshotCache(file: folder.appendingPathComponent("c.json"))
		let store = Store(bridge: makeBridge(fake), cache: cache)
		var changes: [Bool] = []
		_ = store.observe { changes.append($0.snapshot) }
		let snap = try JSONValue(encoding: makeSnapshot())
		fake.acts["snapshot"] = [.answer(snap), .answer(snap), .notRunning, .answer(["schema": 1])]
		await store.refresh()
		await store.refresh()
		#expect(changes == [true, false] && store.reach == .ok && store.snapshot == makeSnapshot())
		await store.refresh()
		#expect(store.reach == .problem("Obsidian is not running.") && store.snapshot != nil)
		await store.refresh()
		#expect(store.reach.problem?.contains("Update the plugin") == true)
	}
}
