import XCTest

class CaptureTests: PuristTests {
	func begin(_ title: String) { tap(the("add")); type(title, in: the("quickText")) }
	func add() { tap(the("addTasks")); gone(the("quickText")) }
	/// From the front to another app and back, which is when what is waiting is sent at once.
	func wake() { XCUIDevice.shared.press(.home); Thread.sleep(forTimeInterval: 0.5); app.activate() }
	func once(_ title: String, line: UInt = #line) { until("\(title) once", 45, line: line) { all(title).count == 1 }; Thread.sleep(forTimeInterval: 1); XCTAssertEqual(all(title).count, 1, line: line) }
}

final class Fields: CaptureTests {
	func testEveryField() {
		begin("\(Z) full")
		tap(the("quickProject")); type("\(Z) Two", in: sheetSearch); tap(the("pickPlace"))
		for (name, typed) in [("Start", "tom"), ("Due", "2w"), ("Scheduled", "+3")] {
			scroll(to: the("\(name) date")); the("\(name) date").tap()
			type(typed, in: the("\(name) typed"))
			tap(the("hideKeyboard"))
			scroll(to: the("\(name) date")); the("\(name) date").tap()
		}
		scroll(to: the("quickRepeat")); type("every week", in: the("quickRepeat"))
		scroll(to: the("quickNote")); type("note one\nnote two", in: the("quickNote"))
		shot("quick-add")
		scroll(to: app.switches["quickFlag"]); app.switches["quickFlag"].switches.firstMatch.tap()
		add()
		until("the task is there") { !lines(two, "\(Z) full").isEmpty }
		let l = lines(two, "\(Z) full")[0]
		for part in ["#task \(Z) full", "🛫 \(day(1))", "📅 \(day(14))", "⏳ \(day(3))", "🔁 every week", "⏫"] { XCTAssert(l.contains(part), "\(part) not in \(l)") }
		XCTAssert(read(two).contains("\(l)\n\t- note one\n\t- note two\n"), read(two))
	}
}

final class Capture: CaptureTests {
	func testStack() {
		begin("\(Z) s1"); tap(the("another"))
		type("\(Z) s2", in: the("quickText")); tap(the("another"))
		type("\(Z) s3", in: the("quickText"))
		tap(app.buttons.matching(identifier: "stacked").firstMatch)
		until("the first is open") { the("quickText").value as? String == "\(Z) s1" }
		the("quickText").typeText(" edited")
		shot("stack")
		XCTAssertEqual(app.buttons["addTasks"].label, "Add 3")
		add()
		until("three, in order") { lines(inbox, "\(Z) s").map { $0.components(separatedBy: "#task ")[1] } == ["\(Z) s1 edited", "\(Z) s2", "\(Z) s3"] }
	}
	func testDraftOutlivesTheApp() {
		begin("\(Z) draft"); tap(the("another")); type("\(Z) half", in: the("quickText"))
		app.terminate()
		launch()
		tap(the("add"))
		until("what was typed is back") { the("quickText").value as? String == "\(Z) half" }
		see(the("stacked"))
		add()
		once("\(Z) draft"); once("\(Z) half")
	}
	func testDiscardAndBadDate() {
		begin("\(Z) bad")
		scroll(to: the("Due date")); the("Due date").tap(); type("someday", in: the("Due typed"))
		tap(the("addTasks")); until("what is wrong is in view") { text("not a date").exists && text("not a date").isHittable }
		tap(the("closeQuickAdd")); tap(button("Discard")); gone(the("quickText"))
		tap(the("add")); scroll(to: button("Bring Back What Was Discarded")); button("Bring Back What Was Discarded").tap()
		until("it is back") { the("quickText").value as? String == "\(Z) bad" }
		XCTAssertEqual(all("\(Z) bad").count, 0)
	}
	func testListNote() {
		if isPad, !the("settings").isHittable { tap(app.buttons["ToggleSidebar"].firstMatch) }
		tap(the("settings")); tap(the("listNotes"))
		type("6. Lists/\(Z) Nowhere\n", in: the("listPath")); see(the("listProblem"))
		replace("6. Lists/\(Z) List\n", in: the("listPath")); see(text("\(Z) List.md"))
		tap(app.navigationBars["List Notes"].buttons.firstMatch); tap(the("done"))
		tap(the("add")); tap(the("quickProject")); type("\(Z) List", in: sheetSearch); tap(the("pickPlace"))
		tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'End of the note'")).firstMatch)
		tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'First'")).firstMatch)
		type("\(Z) line", in: the("quickText"))
		add()
		until("under its heading") { read(list).contains("# First\n- one\n- \(Z) line\n") }
	}
	func testTags() {
		begin("\(Z) tagged #")
		let tag = see(the("tag")).label
		the("tag").tap()
		until("completed") { (the("quickText").value as? String)?.hasPrefix("\(Z) tagged \(tag)") == true }
		add()
		until("it landed") { all("\(Z) tagged").first?.contains(tag) == true }
	}
}

/// Nothing may be lost or saved twice, whatever happens to the server or the app.
final class Trouble: CaptureTests {
	func testServerOffThenAppKilled() {
		see(the("add"))
		control("mode/down")
		begin("\(Z) off 1"); tap(the("another")); type("\(Z) off 2", in: the("quickText")); add()
		open("\(Z) One"); tap(row("\(Z) plain").buttons["circle"])
		Thread.sleep(forTimeInterval: 1)
		XCTAssertEqual(all("\(Z) off").count, 0)
		app.terminate()
		launch()
		scroll(to: the("needsAttention"), sidebar: true); the("needsAttention").tap(); see(text("\(Z) off 1")); see(text("\(Z) off 2")); shot("waiting")
		tap(button("Done"))
		control("mode/ok")
		wake()
		once("\(Z) off 1"); once("\(Z) off 2")
		until("it was completed", 45) { lines(one, "\(Z) plain").allSatisfy { $0.contains("[x]") } }
	}
	func testAnswerLost() {
		see(the("add"))
		control("mode/lost")
		begin("\(Z) lost"); add()
		until("the server has it") { all("\(Z) lost").count == 1 }
		Thread.sleep(forTimeInterval: 2)
		control("mode/ok"); wake()
		until("it was asked again with the same key", 45) { let k = sent.filter { $0["path"]!.contains("tasks") }; return k.count > 1 && k.contains { $0["mode"] == "ok" } }
		XCTAssertEqual(Set(sent.map { $0["key"]! }).count, 1)
		once("\(Z) lost")
		wake(); gone(the("attentionNotice"), 2)
	}
	func testKilledMidSend() {
		for (i, wait) in [0.0, 0.15, 0.6].enumerated() {
			see(the("add"))
			control("mode/hold")
			begin("\(Z) kill \(i)"); tap(the("addTasks"))
			Thread.sleep(forTimeInterval: wait)
			app.terminate()
			control("mode/ok")
			launch()
			once("\(Z) kill \(i)")
		}
		XCTAssertFalse(the("attentionNotice").exists)
	}
	func testChangesTurnedOff() {
		control("mode/readonly")
		app.terminate(); launch()
		see(the("notice")); see(text("Changes are turned off"))
		begin("\(Z) waits"); add()
		Thread.sleep(forTimeInterval: 2)
		XCTAssertEqual(all("\(Z) waits").count, 0); XCTAssertFalse(the("attentionNotice").exists)
		control("mode/ok"); wake()
		once("\(Z) waits")
	}
	func testShareFromSafari() {
		let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
		for (title, mode) in [("\(Z) shared", "ok"), ("\(Z) shared offline", "down")] {
			control("mode/ok")
			safari.launch()
			safari.open(URL(string: "\(server)/__page")!)
			see(safari.staticTexts["\(Z) heading"], 15)
			control("mode/\(mode)")
			if safari.buttons["ShareButton"].waitForExistence(timeout: 4) { safari.buttons["ShareButton"].tap() } else { safari.buttons["Share"].firstMatch.tap() }
			let purist = safari.cells.matching(NSPredicate(format: "label CONTAINS 'Purist'")).firstMatch
			if !purist.waitForExistence(timeout: 8) { print(safari.debugDescription) }
			tap(purist)
			let field = safari.descendants(matching: .any).matching(identifier: "shareTitle").firstMatch
			see(field, 10)
			until("the page is read") { field.value as? String == "\(Z) page title" }
			if mode == "ok" { shot("share"); try? safari.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(env["PURIST_SHOTS"]!)/share.png")) }
			replace(title, in: field)
			safari.descendants(matching: .any).matching(identifier: "shareSave").firstMatch.tap()
			XCTAssert(field.waitForNonExistence(timeout: 15))
			if mode == "down" { XCTAssertEqual(all(title).count, 0); control("mode/ok"); app.activate() }
			until("\(title) in the Inbox", 30) { lines(inbox, title).filter { $0.hasSuffix(title) }.count == 1 }
			XCTAssert(read(inbox).contains("\(title)\n\t- \(server)/__page"), notes()[inbox]!)
		}
	}
	/// The shortcut the Action button, Siri and Shortcuts use, over whatever sheet is open.
	func testShortcut() throws {
		tap(the("settings")); see(the("testConnection"))
		let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
		shortcuts.launch()
		for name in ["Continue", "Not Now"] where shortcuts.buttons[name].waitForExistence(timeout: 2) { shortcuts.buttons[name].tap() }
		let mine = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'New Task'")).firstMatch
		for _ in 0..<3 where !mine.exists {
			let app = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Purist'")).firstMatch
			if app.waitForExistence(timeout: 3), app.isHittable { app.tap() } else { shortcuts.swipeUp() }
			_ = mine.waitForExistence(timeout: 2)
		}
		if !mine.exists { shot("failed-shortcut"); print(shortcuts.debugDescription) }
		tap(mine)
		see(the("quickText"), 12)
		type("\(Z) from a shortcut", in: the("quickText")); add()
		once("\(Z) from a shortcut")
	}
}
