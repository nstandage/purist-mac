import Foundation
import Testing
@testable import PuristCore

/// What both apps' screens share.
@Suite struct InterfaceTests {
	func project(_ path: String, status: String = "active", due: String? = nil) -> Project {
		Project(path: path, name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, status: status, area: nil, parentPath: nil, sequential: false, ongoing: false, start: nil, due: due, order: nil, live: true, kind: .live, openTasks: 0)
	}
	func snap(_ projects: [Project]) -> Snapshot { var s = makeSnapshot(tasks: []); s.projects = projects; return s }

	@Test func aRenamedProjectIsFollowed() {
		let old = snap([project("P/A.md"), project("P/B.md")])
		#expect(snap([project("P/New.md"), project("P/B.md")]).renamed("P/A.md", from: old, name: "A") == "P/New.md")
		#expect(snap([project("Q/A.md"), project("P/B.md")]).renamed("P/A.md", from: old, name: "A") == "Q/A.md")
	}
	@Test func anotherProjectIsNotTakenForIt() {
		let old = snap([project("P/A.md"), project("P/B.md"), project("Q/A.md")])
		#expect(snap([project("P/B.md"), project("Q/A.md")]).renamed("P/A.md", from: old, name: "A") == nil)
		#expect(snap([project("P/B.md"), project("Q/A.md"), project("P/New.md", due: "2027-01-01")]).renamed("P/A.md", from: old, name: "A") == nil)
		#expect(snap([project("P/New.md"), project("P/Other.md"), project("Q/A.md")]).renamed("P/A.md", from: old, name: "A") == nil)
		#expect(old.renamed("P/A.md", from: old, name: "A") == nil)
	}

	@Test func aDraftGoesBelowWhatIsUnderATask() {
		let all = [makeTask("P/A.md", 1, "a", kids: ["P/A.md:2"]), makeTask("P/A.md", 2, "a1", parent: "P/A.md:1"), makeTask("P/A.md", 3, "b")]
		let s = makeSnapshot(tasks: all, upcoming: [makeSection("today", "Today", ["P/A.md:1", "P/A.md:3"])])
		var t = TaskTracker(); t.update(to: s.tasks)
		var o = OpenState(); o.tasks = [t.id("P/A.md:1")!]
		var c = ListState(snapshot: s, ids: t, open: o, closed: [:], touched: []).content(.upcoming, after: nil)
		let a = c.rows[0].id
		#expect(c.insertDraft(beside: a, above: false).spot == .after(t.id("P/A.md:1")!))
		#expect(c.items.map { if case .draft = $0 { true } else { false } } == [false, false, false, true, false])
		#expect(c.insertDraft(beside: a, above: true).spot == .before(t.id("P/A.md:1")!))
		#expect(c.items.filter { if case .draft = $0 { true } else { false } }.count == 1)
		// Upcoming has an order of its own.
		#expect(c.spot(at: 1, on: false, inbox: "I.md") == nil)
	}

	func share(_ set: (inout Shareable) -> Void) -> [String] { var s = Shareable(); set(&s); return [s.task.title, s.task.note] }
	@Test func aPageBecomesATaskWithItsLink() {
		#expect(share { $0.pageTitle = " A  page\n"; $0.urls = ["https://x.y/z"]; $0.texts = ["A  page"] } == ["A page", "https://x.y/z"])
		#expect(share { $0.pageTitle = "A page"; $0.urls = ["https://x.y/z"]; $0.selection = "Quoted" } == ["A page", "https://x.y/z\nQuoted"])
	}
	@Test func textBecomesATitleAndANote() {
		#expect(share { $0.texts = ["Buy milk\nand eggs\n\nsoon"] } == ["Buy milk", "and eggs\n\nsoon"])
		#expect(share { $0.texts = ["https://x.y/z"] } == ["https://x.y/z", ""])
		#expect(share { $0.texts = ["Look at this", "https://x.y/z"] } == ["Look at this", "https://x.y/z"])
		#expect(share { _ in } == ["", ""])
	}
}
