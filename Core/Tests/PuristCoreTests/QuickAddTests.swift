import Foundation
import Testing
@testable import PuristCore

@Suite struct DateInputTests {
	// A Monday.
	let today = "2026-12-28"
	@Test(arguments: [
		("today", "2026-12-28"), ("TOD ", "2026-12-28"), ("tomorrow", "2026-12-29"), ("tom", "2026-12-29"),
		("+3", "2026-12-31"), ("3d", "2026-12-31"), ("+ 3", nil), ("2w", "2027-01-11"), ("+2w", "2027-01-11"), ("2 w", "2027-01-11"), ("3", nil),
		("mon", "2027-01-04"), ("tue", "2026-12-29"), ("sunday", "2027-01-03"), ("su", nil), ("thurs", "2026-12-31"), ("mondays", nil),
		("2027-1-5", "2027-01-05"), ("2020-01-05", "2020-01-05"), ("2027-02-30", nil),
		("12/28", "2026-12-28"), ("12/27", "2027-12-27"), ("2/30", nil), ("13/1", nil), ("2/29", nil),
		("dec 31", "2026-12-31"), ("jan5", "2027-01-05"), ("January 5", "2027-01-05"), ("sept. 3", "2027-09-03"), ("foo 3", nil), ("next week", nil),
	] as [(String, String?)])
	func reads(_ typed: String, _ expected: String?) {
		let r = DateInput(typed, today: today)
		#expect(r == (expected.map(DateInput.day) ?? .unreadable), "\(typed)")
	}
	@Test func emptyIsNoDate() { #expect(DateInput("  ", today: today) == .none) }
	@Test func aTypedDateKeepsItsDay() {
		var f = DateField()
		f.type("tom", today: "2026-12-28")
		f.type("tom", today: "2026-12-29")
		#expect(f.day == "2026-12-29")
	}
}

@Suite struct DayChangeTests {
	@Test(arguments: [
		(.set("2027-03-01"), "2027-01-31", "2027-03-01"), (.clear, "2027-01-31", nil), (.addDay, "2027-01-31", "2027-02-01"), (.addWeek, "2026-12-28", "2027-01-04"),
		(.addMonth, "2027-01-31", "2027-02-28"), (.addMonth, "2028-01-31", "2028-02-29"), (.addMonth, "2026-12-15", "2027-01-15"), (.addDay, nil, "2027-06-11"), (.addMonth, nil, "2027-07-10"),
	] as [(DayChange, String?, String?)])
	func changes(_ change: DayChange, _ was: String?, _ now: String?) { #expect(change.apply(to: was, today: "2027-06-10") == now) }
	@Test func aMonthIsSixWholeWeeks() {
		// January 2027 starts on a Friday.
		let sunday = Day.monthGrid("2027-01-20", firstWeekday: 1), monday = Day.monthGrid("2027-01-20", firstWeekday: 2)
		#expect(sunday.count == 42 && sunday[0] == "2026-12-27" && sunday[5] == "2027-01-01")
		#expect(monday[0] == "2026-12-28" && monday[41] == "2027-02-07")
		// August 2027 starts on a Sunday.
		#expect(Day.monthGrid("2027-08-31", firstWeekday: 1)[0] == "2027-08-01")
		#expect(Day.monthTitle("2027-08-31", locale: Locale(identifier: "en_US")) == "August 2027")
	}
}

@Suite struct PlaceSearchTests {
	func names(_ typed: String) -> [String] {
		let projects = [
			makeProject("Garden shed", kind: .someday), makeProject("New garden"), makeProject("Garden path"), makeProject("Begardening"),
			makeProject("Garden old", kind: .other), makeProject("Garden wait", kind: .onHold),
		]
		return PlaceSearch.matches(typed, projects: projects, lists: [("L/Garden list.md", "Garden list")]).map(\.destination.name)
	}
	@Test func ranksByKindThenMatch() {
		#expect(names("gard") == ["Garden list", "Garden path", "New garden", "Begardening", "Garden wait", "Garden shed"])
		#expect(names("path gar") == ["Garden path"])
		#expect(names("nothing") == [])
		#expect(names("").count == 6)
	}
	@Test func finishesOnlyKnownTags() {
		let known = ["#context/home", "#context/shop"]
		#expect(TagInput.suggestions("Buy #ho", cursor: 7, known: known)?.tags == ["#context/home"])
		#expect(TagInput.suggestions("Buy #", cursor: 5, known: known)?.tags == known)
		#expect(TagInput.suggestions("Buy #context/s", cursor: 14, known: known)?.range == NSRange(location: 4, length: 10))
		#expect(TagInput.suggestions("Buy #context/home", cursor: 17, known: known) == nil)
		#expect(TagInput.suggestions("Buy ho", cursor: 6, known: known) == nil)
		#expect(TagInput.suggestions("a#ho", cursor: 4, known: known) == nil)
	}
}

@Suite struct DraftTests {
	func entry(_ text: String) -> Entry { var e = Entry(); e.text = text; return e }

	@Test func stackingAndEditing() throws {
		var d = Draft()
		d.form = entry("one"); d.commit()
		d.form = entry("two"); d.commit()
		d.form.text = "half"
		d.edit(d.stack[0].id)
		#expect(d.form.text == "one")
		d.form.text = "ONE"
		#expect(try d.all().get().map(\.text) == ["ONE", "two", "half"])
		d.commit()
		#expect(d.stack.map(\.text) == ["ONE", "two"] && d.form.text == "half")
		d.edit(d.stack[1].id)
		d.remove(d.stack[1].id)
		#expect(d.stack.count == 1 && d.form.text == "half")
	}
	@Test func whatIsMissingIsFound() {
		var d = Draft()
		guard case .failure(let p) = d.all() else { Issue.record("empty"); return }
		#expect(p.field == .text)
		d.form = entry("x")
		d.form.due.type("soonish", today: "2026-12-28")
		guard case .failure(let q) = d.all() else { Issue.record("date"); return }
		#expect(q.field == .due)
		d.form.due.type("", today: "2026-12-28")
		d.form.projectText = "Gard"
		#expect(d.form.problem?.field == .project)
	}
	@Test func requests() {
		var e = entry(" Call  Sam ")
		e.due.type("tom", today: "2026-12-28")
		e.priority = .high
		e.note = "a\nb"
		#expect(e.request.method == "tasks.add")
		#expect(e.request.params == ["fields": ["text": "Call Sam", "due": "2026-12-29", "priority": "high"], "projectPath": .null, "notes": "a\nb"])
		e.destination = .list(path: "L.md", name: "L")
		e.heading = Heading(level: 2, title: "Food", line: 4)
		#expect(e.request.method == "lists.append")
		#expect(e.request.params == ["path": "L.md", "text": "Call  Sam", "heading": ["level": 2, "title": "Food", "line": 4]])
	}
	@Test func savedDiscardedAndRestored() throws {
		let file = DraftFile(folder: temporaryFolder())
		var d = Draft()
		d.form = entry("keep"); d.commit(); d.form.text = "half"
		try file.save(d)
		#expect(file.load() == d)
		try file.discard(d)
		#expect(file.load().isEmpty)
		#expect(file.takeDiscarded() == d)
		#expect(file.load() == d && file.takeDiscarded() == nil)
	}
	@Test func whatWasQueuedIsNotOfferedAgain() {
		var d = Draft()
		d.form = entry("one"); d.commit(); d.form.text = "two"
		d.drop([d.stack[0].id, d.form.id])
		#expect(d.isEmpty)
	}
}

@MainActor @Suite struct OutboxTests {
	let fake = FakeObsidian()
	let folder = temporaryFolder()
	var file: URL { folder.appendingPathComponent("outbox.json") }
	func make() -> Outbox { Outbox(bridge: makeBridge(fake, folder: folder.appendingPathComponent("spool")), file: file, delays: [0.02]) }
	func add(_ text: String, waits: Bool = true) -> OutboxItem { OutboxItem(method: "tasks.add", params: ["fields": ["text": .string(text)]], title: text, waits: waits) }
	var sent: [String] { fake.calls.filter { $0.method == "tasks.add" }.compactMap { $0.params["fields"]?["text"]?.string } }
	var saved: [OutboxItem] { (try? JSONDecoder().decode([OutboxItem].self, from: Data(contentsOf: file))) ?? [] }
	func settle(_ box: Outbox) async { for _ in 0..<400 { await box.idle(); if box.waiting.isEmpty { return }; try? await Task.sleep(nanoseconds: 5_000_000) } }

	@Test func sendsInOrderAndForgets() async throws {
		let box = make()
		try box.enqueue([add("a"), add("b"), add("c")])
		#expect(saved.count == 3)
		await settle(box)
		#expect(sent == ["a", "b", "c"] && box.items.isEmpty && saved.isEmpty && !fake.overlapped)
	}
	@Test func keepsTryingWhileObsidianIsClosed() async throws {
		fake.acts["tasks.add"] = [.notRunning, .notRunning]
		let box = make()
		try box.enqueue([add("a"), add("b")])
		await settle(box)
		#expect(sent == ["a", "a", "a", "b"] && box.items.isEmpty)
	}
	@Test func readOnlyKeepsWaiting() async throws {
		fake.acts["tasks.add"] = [.refuse(PuristError(code: "read_only", message: "Off"))]
		let box = make()
		try box.enqueue([add("a")])
		await settle(box)
		#expect(sent == ["a", "a"] && box.items.isEmpty)
	}
	@Test func aRefusalNeedsAttentionAndTheRestGoOn() async throws {
		fake.acts["tasks.add"] = [.fail(PuristError(code: "conflict", message: "No such project"))]
		let box = make()
		try box.enqueue([add("a"), add("b")])
		await settle(box)
		#expect(sent == ["a", "b"])
		#expect(box.attention.map(\.reason) == ["No such project"] && saved.count == 1)
		try box.sendAgain(box.attention[0].id)
		await settle(box)
		#expect(sent == ["a", "b", "a"] && box.items.isEmpty)
	}
	@Test func anUnknownOutcomeIsNeverSentAgainByItself() async throws {
		fake.acts["tasks.add"] = [.startOnly]
		fake.state = ["state": "unknown"]
		var box = make()
		try box.enqueue([add("a")])
		await settle(box)
		#expect(box.attention.first?.isUnknown == true)
		// Nor after the app is opened again.
		box = make()
		box.run()
		await box.idle()
		#expect(sent == ["a"] && box.attention.count == 1)
	}
	@Test func killedAfterPuristDidIt() async throws {
		// The app died while sending; Purist finished it.
		let id = RequestID()
		var item = add("a")
		item.state = .sending(id, Date())
		let first = makeBridge(fake, folder: folder.appendingPathComponent("spool"))
		_ = await first.write(id, item.method, item.params, readOnly: false)
		try JSONEncoder().encode([item]).write(to: file)
		let box = make()
		box.run()
		await settle(box)
		#expect(sent == ["a"] && box.items.isEmpty)
	}
	@Test func killedBeforePuristSawIt() async throws {
		var item = add("a")
		item.state = .sending(RequestID(), Date())
		try JSONEncoder().encode([item]).write(to: file)
		let box = make()
		box.run()
		await settle(box)
		#expect(sent == ["a"] && box.items.isEmpty)
	}
	@Test func anActionNowIsNotKept() async throws {
		fake.acts["tasks.add"] = [.notRunning]
		let box = make()
		guard case .failure(.notSent) = await box.perform(add("a", waits: false)) else { Issue.record("sent"); return }
		#expect(box.items.isEmpty && saved.isEmpty)
		guard case .success = await box.perform(add("b", waits: false)) else { Issue.record("not sent"); return }
	}
	@Test func notReadyHoldsEverythingBack() async throws {
		let box = make()
		var tries = 0
		box.ready = { tries += 1; return tries < 3 ? "Starting" : nil }
		try box.enqueue([add("a")])
		await settle(box)
		#expect(sent == ["a"] && tries == 3)
	}
	@Test func turnedOffHoldsEverythingBack() async throws {
		let box = make()
		var on = false
		box.allowed = { on }
		try box.enqueue([add("a")])
		await box.idle()
		#expect(sent.isEmpty && box.waiting.count == 1)
		on = true
		box.run()
		await settle(box)
		#expect(sent == ["a"])
	}
	@Test func oldOnesAreNotSentByThemselves() async throws {
		var item = add("a")
		item.createdAt = Date().addingTimeInterval(-30 * 86_400)
		let box = make()
		try box.enqueue([item])
		await box.idle()
		#expect(sent.isEmpty && box.attention.count == 1)
	}
	@Test func anUnreadableQueueIsPutAside() throws {
		try Data("{oops".utf8).write(to: file)
		let box = make()
		#expect(box.unreadable.map { FileManager.default.fileExists(atPath: $0.path) } == true)
	}
	@Test func whatCannotBeSavedIsNotSent() async {
		let box = Outbox(bridge: makeBridge(fake), file: URL(fileURLWithPath: "/nonexistent/x/outbox.json"))
		#expect(throws: (any Error).self) { try box.enqueue([add("a")]) }
		await box.idle()
		#expect(sent.isEmpty && box.items.isEmpty)
	}
}
