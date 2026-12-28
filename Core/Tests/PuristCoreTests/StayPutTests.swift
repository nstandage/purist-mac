import Foundation
import Testing
@testable import PuristCore

/// a, b (with kids b1, b2), c in one note, shown in one section, and a second section.
@Suite struct StayPutTests {
	func task(_ n: Int, _ text: String, kids: [String] = [], parent: String? = nil) -> PuristTask { makeTask("P/A.md", n, text, kids: kids, parent: parent) }
	func snap(_ tasks: [PuristTask], _ sections: [(String, [Int])]) -> Snapshot {
		makeSnapshot(tasks: tasks, upcoming: sections.map { makeSection($0.0, $0.0.capitalized, $0.1.map { "P/A.md:\($0)" }) })
	}
	var all: [PuristTask] { [task(1, "a"), task(2, "b", kids: ["P/A.md:3", "P/A.md:4"]), task(3, "b1", parent: "P/A.md:2"), task(4, "b2", parent: "P/A.md:2"), task(5, "c"), task(6, "d")] }
	func state(_ s: Snapshot, _ t: TaskTracker, open: [TaskID] = [], closed: [TaskID: ClosedRow] = [:], touched: Set<TaskID> = []) -> ListState {
		var o = OpenState(); o.tasks = Set(open)
		return ListState(snapshot: s, ids: t, open: o, closed: closed, touched: touched)
	}
	func say(_ c: ListContent) -> [String] {
		c.items.map { item in
			switch item {
			case .header(_, let t): return "# \(t)"
			case .row(let r): return String(repeating: ">", count: r.depth) + r.task.text + (r.standing == .listed ? "" : r.standing == .left ? " left" : " done")
			case .nothing: return "nothing"
			case .draft: return "draft"
			case .dueProject(let d): return "[\(d.project.name)]"
			}
		}
	}
	func done(_ s: Snapshot, _ t: TaskTracker, _ id: TaskID) -> [TaskID: ClosedRow] {
		var out: [TaskID: ClosedRow] = [:]
		func add(_ i: TaskID) {
			let task = s.tasks[t.key(i)!]!, kids = task.kids.compactMap { t.id($0) }
			out[i] = ClosedRow(task: task, standing: .completed, root: id, kids: kids)
			kids.forEach(add)
		}
		add(id)
		return out
	}

	@Test func finishedRowsStayTickedUntilCleanUp() {
		let s = snap(all, [("today", [1, 2, 5]), ("later", [6])])
		var t = TaskTracker(); t.update(to: s.tasks)
		let b = t.id("P/A.md:2")!
		let first = state(s, t, open: [b]).content(.upcoming, after: nil)
		#expect(say(first) == ["# Today", "a", "b", ">b1", ">b2", "c", "# Later", "d"])
		let closed = done(s, t, b)
		// At once, while Purist still lists it.
		let early = state(s, t, open: [b], closed: closed, touched: [b]).content(.upcoming, after: first)
		#expect(say(early) == ["# Today", "a", "b done", ">b1 done", ">b2 done", "c", "# Later", "d"])
		// And once it no longer does, with the lines below it moved.
		t.release(Set(closed.keys))
		let after = snap([task(1, "a"), task(2, "c"), task(3, "d")], [("today", [1, 2]), ("later", [3])])
		t.update(to: after.tasks)
		let next = state(after, t, open: [b], closed: closed, touched: [b]).content(.upcoming, after: early)
		#expect(say(next) == say(early))
		#expect(next.rows.map(\.id) == early.rows.map(\.id))
		#expect(say(state(after, t, closed: closed).content(.upcoming, after: nil)) == ["# Today", "a", "c", "# Later", "d"])
	}

	@Test func aSectionKeepsItsHeadingWhileItsLastRowStays() {
		let s = snap(all, [("today", [1]), ("later", [6])])
		var t = TaskTracker(); t.update(to: s.tasks)
		let a = t.id("P/A.md:1")!, closed = done(s, t, a)
		let first = state(s, t).content(.upcoming, after: nil)
		t.release([a])
		let after = snap([task(5, "d")], [("later", [5])])
		t.update(to: after.tasks)
		#expect(say(state(after, t, closed: closed, touched: [a]).content(.upcoming, after: first)) == ["# Today", "a done", "# Later", "d"])
		#expect(say(state(after, t, closed: closed).content(.upcoming, after: nil)) == ["# Later", "d"])
	}

	@Test func anEditedTaskStaysThoughItBelongsElsewhere() {
		let s = snap(all, [("today", [1, 2, 5]), ("later", [6])])
		var t = TaskTracker(); t.update(to: s.tasks)
		let a = t.id("P/A.md:1")!, first = state(s, t).content(.upcoming, after: nil)
		let after = snap(all, [("today", [2, 5]), ("later", [6, 1])])
		t.update(to: after.tasks)
		let kept = state(after, t, touched: [a]).content(.upcoming, after: first)
		#expect(say(kept) == ["# Today", "a left", "b", "c", "# Later", "d"])
		// Untouched, it follows Purist.
		#expect(say(state(after, t).content(.upcoming, after: first)) == ["# Today", "b", "c", "# Later", "d", "a"])
		// Sorted differently in the same section, it stays too, and still belongs.
		let resorted = snap(all, [("today", [2, 5, 1]), ("later", [6])])
		#expect(say(state(resorted, t, touched: [a]).content(.upcoming, after: first)) == ["# Today", "a", "b", "c", "# Later", "d"])
	}

	@Test func aDeletedTaskGoesAtOnce() {
		let s = snap(all, [("today", [1, 5])])
		var t = TaskTracker(); t.update(to: s.tasks)
		let a = t.id("P/A.md:1")!, first = state(s, t).content(.upcoming, after: nil)
		let after = snap([task(4, "c")], [("today", [4])])
		t.update(to: after.tasks)
		#expect(say(state(after, t, touched: [a]).content(.upcoming, after: first)) == ["# Today", "c"])
	}

	@Test func aFinishedSubtaskStaysUnderItsOpenParent() {
		let s = snap(all, [("today", [2, 5])])
		var t = TaskTracker(); t.update(to: s.tasks)
		let b = t.id("P/A.md:2")!, b1 = t.id("P/A.md:3")!, closed = done(s, t, b1)
		let first = state(s, t, open: [b]).content(.upcoming, after: nil)
		t.release([b1])
		let after = snap([task(2, "b", kids: ["P/A.md:4"]), task(4, "b2", parent: "P/A.md:2"), task(5, "c")], [("today", [2, 5])])
		t.update(to: after.tasks)
		let kept = state(after, t, open: [b], closed: closed, touched: [b1]).content(.upcoming, after: first)
		#expect(say(kept) == ["# Today", "b", ">b1 done", ">b2", "c"])
		// Closing the triangle hides it, like the others.
		#expect(say(state(after, t, closed: closed, touched: [b1]).content(.upcoming, after: kept)) == ["# Today", "b", "c"])
	}

	@Test func theNextOccurrenceIsNotTheFinishedOne() {
		let s = snap([task(1, "daily")], [("today", [1])])
		var t = TaskTracker(); t.update(to: s.tasks)
		let old = t.id("P/A.md:1")!, closed = done(s, t, old), first = state(s, t).content(.upcoming, after: nil)
		t.release([old])
		t.update(to: s.tasks)
		#expect(t.id("P/A.md:1") != old)
		#expect(say(state(s, t, closed: closed, touched: [old]).content(.upcoming, after: first)).sorted() == ["# Today", "daily", "daily done"])
	}

	@Test func undoBringsTheSameTaskBack() {
		let s = snap(all, [("today", [1, 5])])
		var t = TaskTracker(); t.update(to: s.tasks)
		let a = t.id("P/A.md:1")!
		t.release([a])
		let without = snap([task(4, "c")], [("today", [4])])
		t.update(to: without.tasks)
		t.expectBack([a: s.tasks["P/A.md:1"]!])
		t.update(to: s.tasks)
		#expect(t.id("P/A.md:1") == a)
	}

	@Test func aTaskBeingTypedKeepsItsPlace() {
		let s = snap(all, [("today", [1, 5])])
		var t = TaskTracker(); t.update(to: s.tasks)
		var first = state(s, t).content(.upcoming, after: nil)
		first.items.insert(.draft(NewRow(section: "today", above: [], depth: 0)), at: 2)
		let after = snap(all + [task(7, "e")], [("today", [7, 1, 5])])
		t.update(to: after.tasks)
		#expect(say(state(after, t).content(.upcoming, after: first)) == ["# Today", "e", "a", "draft", "c"])
	}
}
