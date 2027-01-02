import XCTest

class TaskTests: PuristTests {
	func circle(_ title: String) -> XCUIElement { row(title).buttons["circle"] }
	func menu(_ title: String, _ item: String, line: UInt = #line) { see(row(title), line: line).press(forDuration: 0.8); tap(button(item), line: line) }
	func line(_ title: String) -> String { lines(one, title).first ?? "" }
}

final class Tasks: TaskTests {
	func testCompleteAndReopen() {
		open("\(Z) One")
		tap(circle("\(Z) plain"))
		has(one, "- [x] #task \(Z) plain ✅ \(day(0))")
		// It stays until the list is left.
		XCTAssertEqual(circle("\(Z) plain").label, "Reopen")
		shot("completed")
		tap(the("undo"))
		until("as it was") { notes() == start }
		tap(circle("\(Z) plain")); until("done") { line("\(Z) plain").contains("[x]") }
		until("ticked") { circle("\(Z) plain").label == "Reopen" }
		tap(circle("\(Z) plain")); until("as it was") { notes() == start }
	}
	func testParentAsksFirst() {
		open("\(Z) One")
		tap(circle("\(Z) parent")); see(app.alerts.firstMatch); tap(app.alerts.buttons["Cancel"])
		XCTAssertEqual(notes(), start)
		tap(circle("\(Z) parent")); tap(app.alerts.buttons["Complete"])
		until("both closed") { line("\(Z) parent").contains("[x]") && line("\(Z) child").contains("[x]") }
		undo()
		// Purist's own setting turns the question off.
		control("set", "const p = app.plugins.plugins.purist; p.settings.confirmSubtasks = false; await p.saveSettings()")
		defer { control("set", "const p = app.plugins.plugins.purist; p.settings.confirmSubtasks = true; await p.saveSettings()") }
		app.terminate(); launch(); open("\(Z) One"); Thread.sleep(forTimeInterval: 1.5)
		tap(circle("\(Z) parent"))
		until("closed without asking") { line("\(Z) child").contains("[x]") }
		undo()
	}
	func testRepeating() {
		open("\(Z) One")
		tap(circle("\(Z) weekly"))
		until("the next one is there") { lines(one, "\(Z) weekly").count == 2 }
		undo()
		menu("\(Z) weekly", "Skip This Time")
		has(one, "- [ ] #task \(Z) weekly 🔁 every week 📅 \(day(7))")
		undo()
	}
	func testSwipes() {
		open("\(Z) One")
		row("\(Z) plain").swipeRight(velocity: .slow); tap(app.buttons["Flag"].firstMatch)
		until("flagged") { line("\(Z) plain").contains("⏫") }
		row("\(Z) plain").swipeRight(velocity: .slow); tap(app.buttons["Due"].firstMatch); tap(the("Due +1w"))
		tap(button("Done"))
		until("dated") { line("\(Z) plain").contains("📅 \(day(7))") }
		row("\(Z) last").swipeLeft(velocity: .slow); tap(app.buttons["Move"].firstMatch)
		type("\(Z) Two", in: sheetSearch); tap(the("pickPlace"))
		has(two, "- [ ] #task \(Z) last")
		row("\(Z) weekly").swipeLeft(velocity: .slow); tap(app.buttons["Delete"].firstMatch)
		if app.alerts.firstMatch.waitForExistence(timeout: 1.5) { app.alerts.buttons["Delete"].tap() }
		until("deleted") { lines(one, "\(Z) weekly").isEmpty }
		undo(4)
	}
	func testDetails() {
		open("\(Z) One"); tap(row("\(Z) plain"))
		replace("\(Z) renamed\n", in: the("title"))
		has(one, "- [ ] #task \(Z) renamed")
		tap(the("Due date")); shot("details"); type("fri\n", in: the("Due typed"))
		until("due") { line("\(Z) renamed").contains("📅") }
		tap(the("Due Clear")); has(one, "- [ ] #task \(Z) renamed")
		tap(the("Due date"))
		type("every month\n", in: app.textFields["Repeat"]); until("repeats") { line("\(Z) renamed").contains("🔁 every month") }
		scroll(to: app.textViews["Note"]); type("a line\nanother", in: app.textViews["Note"])
		if isPad { tap(button("Done")) } else { tap(the("done")) }
		until("the note") { read(one).contains("\n\t- a line\n\t- another\n") }
		undo(5)
	}
}

final class Order: TaskTests {
	func testSelectSeveral() {
		open("\(Z) One")
		tap(the("listMenu")); tap(button("Select"))
		tap(row("\(Z) plain")); tap(row("\(Z) last"))
		see(app.staticTexts["2 Selected"]); shot("selecting")
		tap(app.buttons["Dates"]); tap(button("Due…")); tap(the("Due Today"))
		until("both due") { line("\(Z) plain").contains("📅 \(day(0))") && line("\(Z) last").contains("📅 \(day(0))") }
		tap(app.buttons["Move"].firstMatch); type("\(Z) Two", in: sheetSearch); tap(the("pickPlace"))
		until("both moved, in order") { lines(two, "#task").map { $0.contains("\(Z) plain") ? "p" : $0.contains("\(Z) last") ? "l" : "o" }.joined() == "opl" }
		tap(button("Done"))
		undo(2)
	}
	/// Completing, cancelling and deleting several at once, each undone in one step.
	func testSeveralAtOnce() {
		open("\(Z) One")
		func select(_ titles: String...) {
			tap(the("listMenu")); tap(button("Select"))
			for t in titles { tap(row("\(Z) \(t)")) }
			see(app.staticTexts["\(titles.count) Selected"])
		}
		select("weekly", "plain", "last")
		tap(app.toolbars.buttons["Complete"].firstMatch)
		until("all complete, and the next weekly one there") { line("\(Z) plain").contains("[x]") && line("\(Z) last").contains("[x]") && lines(one, "\(Z) weekly").count == 2 }
		tap(button("Done")); undo()
		select("plain", "last")
		tap(app.toolbars.buttons["More"].firstMatch); tap(button("Cancel Task"))
		until("both cancelled") { line("\(Z) plain").hasPrefix("- [-]") && line("\(Z) last").hasPrefix("- [-]") }
		if button("Done").exists { button("Done").tap() }
		undo()
		select("parent", "last")
		tap(app.toolbars.buttons["Delete"].firstMatch); tap(app.alerts.buttons["Delete"])
		until("both gone, with what is under them, and nothing else") { lines(one, "- [ ]").count == 2 && !read(one).contains("a note") && read(one).contains("\(Z) weekly") && read(one).contains("\(Z) plain") }
		if button("Done").exists { button("Done").tap() }
		undo()
	}
	func testMoveUnderAndAddBelow() {
		open("\(Z) One")
		menu("\(Z) last", "Move Under…"); tap(app.buttons.matching(identifier: "pickTask").containing(NSPredicate(format: "label == %@", "\(Z) plain")).firstMatch)
		until("nested") { read(one).contains("- [ ] #task \(Z) plain\n\t- [ ] #task \(Z) last\n") }
		undo()
		menu("\(Z) plain", "Add Below"); see(the("newTaskField")).typeText("\(Z) below\n")
		until("added there") { read(one).contains("\(Z) plain\n- [ ] #task \(Z) below\n- [ ] #task \(Z) last") }
		see(row("\(Z) below"))
		undo()
	}
	func testReorder() {
		open("\(Z) One")
		let from = see(row("\(Z) last")).coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)), to = row("\(Z) weekly").coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.1))
		from.press(forDuration: 0.7, thenDragTo: to, withVelocity: 150, thenHoldForDuration: 0.5)
		until("moved up") { let n = read(one); return n.range(of: "\(Z) last")!.lowerBound < n.range(of: "\(Z) weekly")!.lowerBound }
		undo()
	}
	func testCancelAndPriority() {
		open("\(Z) One")
		menu("\(Z) plain", "Cancel Task"); until("cancelled") { line("\(Z) plain").hasPrefix("- [-]") }
		undo()
		see(row("\(Z) plain")).press(forDuration: 0.8); tap(button("Priority")); tap(button("Low"))
		until("low") { line("\(Z) plain").contains("🔽") }
		undo()
	}
	/// Something else changes a task while a completion for it waits. It must not be done to the wrong line, or be lost quietly.
	func testChangedElsewhere() {
		open("\(Z) One"); see(row("\(Z) plain"))
		control("mode/down")
		tap(circle("\(Z) plain"))
		Thread.sleep(forTimeInterval: 1)
		control("set", "const f = app.vault.getAbstractFileByPath('\(one)'); await app.vault.process(f, (t) => t.replace('\(Z) plain', '\(Z) altered'))")
		Thread.sleep(forTimeInterval: 1)
		let now = notes()
		control("mode/ok"); XCUIDevice.shared.press(.home); Thread.sleep(forTimeInterval: 0.5); app.activate()
		tap(the("attentionNotice")); see(text("\(Z) plain")); shot("attention")
		XCTAssertEqual(notes(), now)
		tap(the("discard"))
		tap(app.buttons.matching(NSPredicate(format: "label == 'Discard' AND identifier != 'discard'")).firstMatch)
		see(text("Nothing needs attention"))
	}
	func testOfflineSaysWhyNot() {
		open("\(Z) One"); control("mode/down")
		// Pulled down, as a person would.
		row("\(Z) weekly").press(forDuration: 0.05, thenDragTo: app.tabBars.firstMatch.exists ? app.tabBars.firstMatch : the("add"), withVelocity: 600, thenHoldForDuration: 0.3)
		see(the("notice"), 15)
		see(row("\(Z) plain")).press(forDuration: 0.8)
		XCTAssertFalse(button("Delete").isEnabled); XCTAssertTrue(button("Complete").isEnabled)
		shot("offline-menu")
	}
}
