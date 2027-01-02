import XCTest

class PlaceTests: PuristTests {
	/// Drags a row in Home above another, by its handle.
	func drag(_ row: String, above other: String) {
		tap(the("new")); tap(button("Reorder Favorites and Projects"))
		func handle(_ s: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder' AND label CONTAINS %@", s)).firstMatch }
		scroll(to: handle(row), sidebar: true)
		// Both in view, with room around them.
		for _ in 0..<4 where !(handle(other).exists && handle(other).isHittable) { app.swipeDown(velocity: .slow) }
		if handle(row).frame.maxY > app.frame.maxY * 0.75 { app.swipeUp(velocity: .slow) }
		handle(row).press(forDuration: 0.3, thenDragTo: handle(other), withVelocity: 200, thenHoldForDuration: 0.4)
		tap(the("doneReordering"))
	}
	func sidebar() {
		if isPad { if !app.searchFields.firstMatch.isHittable { tap(app.buttons["ToggleSidebar"].firstMatch) } } else { tap(app.tabBars.buttons["Home"]) }
	}
}

final class Projects: PlaceTests {
	func testNewProjectRenameAndDetails() {
		sidebar(); tap(the("new")); tap(button("New Project…"))
		type("\(Z) Made", in: the("projectName")); shot("new-project"); tap(the("createProject"))
		let made = "4. Projects/\(Z) Made.md"
		until("the note is made") { read(made).contains("status: active") }
		see(app.navigationBars["\(Z) Made"], 15)
		tap(the("listMenu")); tap(button("Project Details"))
		replace("\(Z) Renamed\n", in: the("title"))
		until("renamed") { !read("4. Projects/\(Z) Renamed.md").isEmpty && read(made).isEmpty }
		tap(the("Due date")); tap(the("Due +1w"))
		until("due") { read("4. Projects/\(Z) Renamed.md").contains("due: \(day(7))") }
		shot("project-details")
		tap(the("Due date")); tap(the("Start date")); tap(the("Start Today"))
		until("starts") { read("4. Projects/\(Z) Renamed.md").contains("start: \(day(0))") }
		tap(the("Start date"))
		let now = "4. Projects/\(Z) Renamed.md"
		tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Status'")).firstMatch); tap(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'hold'")).firstMatch)
		until("on hold") { read(now).range(of: "status: .*hold", options: .regularExpression) != nil }
		tap(app.switches.matching(NSPredicate(format: "label == 'Sequential'")).firstMatch.switches.firstMatch)
		until("not sequential") { read(now).contains("sequential: false") }
		tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Area'")).firstMatch); tap(button("\(Z) Area"))
		until("in its area") { read(now).contains("[[\(Z) Area]]") }
		tap(the("Parent")); type("\(Z) One", in: sheetSearch); tap(the("pickPlace"))
		until("under its parent") { read(now).contains("[[\(Z) One]]") }
		if !isPad { tap(the("done")) }
		see(app.navigationBars["\(Z) Renamed"])
	}
	func testTurnIntoProject() {
		open("\(Z) One")
		see(row("\(Z) last")).press(forDuration: 0.8); tap(button("Turn into Project…")); tap(the("createProject"))
		until("it is a project") { !read("4. Projects/\(Z) last.md").isEmpty && lines(one, "\(Z) last").isEmpty }
		see(app.navigationBars["\(Z) last"], 15)
	}
	func testWarnsWhenAnotherTaskDepends() {
		control("set", "await app.vault.process(app.vault.getAbstractFileByPath('\(one)'), (t) => t.replace('\(Z) last', '\(Z) last 🆔 \(Z.lowercased())1').replace('\(Z) plain', '\(Z) plain ⛔ \(Z.lowercased())1'))")
		Thread.sleep(forTimeInterval: 1); app.terminate(); launch()
		let now = notes()
		open("\(Z) One")
		see(row("\(Z) last")).press(forDuration: 0.8); tap(button("Turn into Project…")); tap(the("createProject"))
		see(text("Other tasks depend on this one")); see(text("\(Z) plain")); shot("dependents")
		tap(app.alerts.buttons["Cancel"])
		Thread.sleep(forTimeInterval: 1); XCTAssertEqual(notes(), now)
	}
	func testMoveToNewProject() {
		open("\(Z) One")
		tap(the("listMenu")); tap(button("Select")); tap(row("\(Z) plain")); tap(row("\(Z) last"))
		tap(app.buttons["Move"].firstMatch); scroll(to: button("New Project…")); button("New Project…").tap()
		type("\(Z) Both", in: the("projectName")); tap(the("createProject"))
		until("both are in it") { lines("4. Projects/\(Z) Both.md", "#task").count == 2 && lines(one, "#task").count == 3 }
	}
}

final class Places: PlaceTests {
	func testProcessInbox() {
		open("\(Z) One"); see(row("\(Z) plain"))
		sidebar(); see(app.buttons.matching(identifier: "place").firstMatch).press(forDuration: 0.8); tap(button("Process Inbox"))
		// The vault's own tasks come first. They are skipped, which changes nothing.
		let title = the("processTitle")
		func skip(to wanted: String) { for _ in 0..<60 where title.value as? String != wanted { let was = title.value as? String; the("processSkip").tap(); until("the next one") { title.value as? String != was } } }
		skip(to: "\(Z) in one")
		shot("process")
		replace("\(Z) moved", in: title); app.typeText("\n")
		type("\(Z) Two", in: the("processSearch")); tap(the("pickPlace"))
		until("it moved with what is under it") { read(two).contains("- [ ] #task \(Z) moved 📅 \(day(1))\n\t- [ ] #task \(Z) under\n\t- in note\n") }
		until("the next one shows") { title.value as? String == "\(Z) in two" }
		tap(the("processUndo")); tap(the("processUndo"))
		until("as it was", 15) { read(two) == start[two] && notes()[inbox] == start[inbox] }
		skip(to: "\(Z) in two")
		tap(the("processComplete")); until("done") { lines(inbox, "\(Z) in two").allSatisfy { $0.contains("[x]") } }
		skip(to: "\(Z) in three")
		tap(the("processMore")); tap(button("Add to New Project…")); type("\(Z) Fresh", in: the("projectName")); tap(the("createProject"))
		until("in a new project") { lines("4. Projects/\(Z) Fresh.md", "\(Z) in three").count == 1 }
		tap(the("closeProcess"))
	}
	/// The other four actions, and the details.
	func testProcessInboxTheRest() {
		sidebar(); see(app.buttons.matching(identifier: "place").firstMatch).press(forDuration: 0.8); tap(button("Process Inbox"))
		let title = the("processTitle")
		func skip(to wanted: String) { see(title); for _ in 0..<60 where title.value as? String != wanted { let was = title.value as? String; the("processSkip").tap(); until("the next one") { title.value as? String != was } } }
		skip(to: "\(Z) in one")
		tap(the("processMore")); tap(button("Edit Details")); tap(the("Start date")); tap(the("Start Today"))
		tap(the("processSkip"))
		until("the date was saved") { lines(inbox, "\(Z) in one")[0].contains("🛫 \(day(0))") }
		skip(to: "\(Z) in two")
		tap(the("processMore")); tap(button("Cancel Task")); until("cancelled") { lines(inbox, "\(Z) in two").first?.hasPrefix("- [-]") == true }
		until("the last") { title.value as? String == "\(Z) in three" }
		tap(the("processMore")); tap(button("Turn into Project…")); tap(the("createProject"))
		until("a project") { !read("4. Projects/\(Z) in three.md").isEmpty && lines(inbox, "\(Z) in three").isEmpty }
		tap(the("closeProcess"))
		sidebar(); app.buttons.matching(identifier: "place").firstMatch.press(forDuration: 0.8); tap(button("Process Inbox"))
		skip(to: "\(Z) in one")
		tap(the("processDelete")); tap(app.alerts.buttons["Delete"])
		until("deleted, with what is under it") { !read(inbox).contains("\(Z) in one") && !read(inbox).contains("\(Z) under") }
	}
}

final class Lists: PlaceTests {
	func testFavorites() {
		open("\(Z) Two")
		tap(the("listMenu")); tap(button("Add to Favorites"))
		sidebar()
		let mine = app.buttons.matching(identifier: "place").containing(NSPredicate(format: "label CONTAINS %@", "\(Z) Two")).firstMatch
		scroll(to: mine, sidebar: true); shot("favorites")
		let first = app.buttons.matching(identifier: "place").element(boundBy: 2), was = first.label
		drag("\(Z) Two", above: was)
		until("it is first") { first.label.contains("\(Z) Two") }
		app.terminate(); launch(); sidebar(); see(first); until("still first") { first.label.contains("\(Z) Two") }
		open("\(Z) Two")
		tap(the("listMenu")); tap(button("Remove from Favorites"))
		tap(the("listMenu")); see(button("Add to Favorites"))
	}
	func testPerspective() {
		sidebar(); tap(the("new")); tap(button("New Perspective…"))
		type("\(Z) View", in: the("perspectiveName"))
		type("blah blah", in: the("query")); until("the error shows") { the("preview").label.count > 3 && !the("preview").label.contains("match") }
		replace("description includes \(Z)\nnot done", in: the("query")); until("the count shows", 15) { the("preview").label == "10 open tasks match." }
		shot("perspective")
		tap(the("savePerspective"))
		see(app.navigationBars["\(Z) View"], 15); see(row("\(Z) plain"))
		tap(the("listMenu")); tap(button("Delete Perspective…")); tap(app.alerts.buttons["Delete"])
		gone(app.navigationBars["\(Z) View"])
	}
	func testPerspectiveGroupsAndAvailable() {
		control("set", "await app.vault.process(app.vault.getAbstractFileByPath('\(one)'), (t) => t.replace('\(Z) last', '\(Z) last 🛫 \(day(5))'))")
		Thread.sleep(forTimeInterval: 1); app.terminate(); launch()
		sidebar(); tap(the("new")); tap(button("New Perspective…"))
		type("\(Z) Grouped", in: the("perspectiveName"))
		type("nonsense ", in: the("query")); the("preview").swipeUp()
		tap(the("savePerspective")); let why = see(the("perspectiveProblem")); until("the reason is in view") { why.frame.minY > app.navigationBars["New Perspective"].frame.maxY - 5 && why.frame.maxY < app.frame.height * 0.6 }
		replace("description includes \(Z)\npath includes Projects\nnot done", in: the("query"))
		scroll(to: app.switches["Only available"].firstMatch)
		tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Group by'")).firstMatch); tap(button("Project"))
		tap(the("savePerspective"))
		see(app.navigationBars["\(Z) Grouped"], 15)
		see(row("\(Z) last")); see(row("\(Z) other"))
		// One heading for each project.
		see(app.staticTexts["\(Z) One"]); see(app.staticTexts["\(Z) Two"]); shot("grouped")
		tap(the("listMenu")); tap(button("Edit Perspective…"))
		scroll(to: app.switches["Only available"].firstMatch); tap(app.switches["Only available"].switches.firstMatch)
		tap(the("savePerspective"))
		gone(row("\(Z) last"), 15); see(row("\(Z) plain"))
		tap(the("listMenu")); tap(button("Delete Perspective…")); tap(app.alerts.buttons["Delete"])
		gone(app.navigationBars["\(Z) Grouped"])
	}
	func testSearch() {
		sidebar(); type("\(Z) child", in: app.searchFields.firstMatch)
		tap(the("foundTask"))
		see(app.navigationBars["\(Z) One"]); see(row("\(Z) child"))
		shot("found")
	}
	func testProjectOrder() {
		sidebar()
		let area = text("\(Z) Area"), a = app.buttons.matching(identifier: "place").containing(NSPredicate(format: "label CONTAINS %@", "\(Z) One")).firstMatch, b = app.buttons.matching(identifier: "place").containing(NSPredicate(format: "label CONTAINS %@", "\(Z) Two")).firstMatch
		scroll(to: b, sidebar: true); see(area)
		XCTAssertLessThan(a.frame.minY, b.frame.minY)
		drag("\(Z) Two", above: "\(Z) One")
		until("the order is saved") { read(two).contains("order:") }
		until("and shown") { b.frame.minY < a.frame.minY }
		shot("projects")
	}
}

/// Pictures to look at, and Apple's own accessibility checks.
final class Looks: PlaceTests {
	private func audit(_ what: String) {
		// Contrast is left out: it reports the system's own grey text and disabled buttons.
		try? app.performAccessibilityAudit(for: [.dynamicType, .elementDetection, .hitRegion, .sufficientElementDescription, .textClipped, .trait]) { issue in
			print("AUDIT \(what): \(issue.compactDescription) — \(issue.element?.debugDescription.components(separatedBy: "\n").first { $0.contains("label") || $0.contains("identifier") } ?? "")")
			return true
		}
	}
	private func tour(_ name: String, audits: Bool) {
		sidebar(); shot("\(name)-home"); if audits { audit("home") }
		open("\(Z) One"); tap(the("disclosure")); see(row("\(Z) child")); shot("\(name)-list"); if audits { audit("list") }
		tap(row("\(Z) parent")); see(the("title")); shot("\(name)-details"); if audits { audit("details") }
		if !isPad { tap(the("done")) }
		tap(the("add")); see(the("quickText")); shot("\(name)-add"); if audits { audit("add") }
	}
	/// With --dark this is done in dark mode.
	func testAudit() { let dark = env["PURIST_DARK"] == "1"; tour(dark ? "dark" : "light", audits: !dark) }
	func testLargeText() {
		app.terminate()
		app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
		app.launch()
		tour("large", audits: false)
	}
	func testRotation() {
		defer { XCUIDevice.shared.orientation = .portrait }
		open("\(Z) One"); see(row("\(Z) plain"))
		XCUIDevice.shared.orientation = .landscapeLeft
		Thread.sleep(forTimeInterval: 1)
		see(row("\(Z) plain")).tap(); see(the("title")); shot("landscape")
		if !isPad, the("done").exists { the("done").tap() }
		XCUIDevice.shared.orientation = .portrait
		Thread.sleep(forTimeInterval: 1)
		see(app.navigationBars["\(Z) One"])
	}
}
