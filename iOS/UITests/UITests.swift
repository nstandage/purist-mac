import XCTest

/// Started by scripts/ios-test.mjs, which makes the notes and the server these need.
class PuristTests: XCTestCase {
	let env = ProcessInfo.processInfo.environment
	let app = XCUIApplication(bundleIdentifier: "com.nathanstandage.purist.ios.dev")
	var start: [String: String] = [:]
	/// What this group's notes and tasks start with.
	var Z: String { env["PURIST_Z"] ?? "ZZ" }
	var server: String { "http://127.0.0.1:\(env["PURIST_PORT"] ?? "0")" }
	var one: String { "4. Projects/\(Z) One.md" }
	var two: String { "4. Projects/\(Z) Two.md" }
	var list: String { "6. Lists/\(Z) List.md" }
	let inbox = "6. Lists/Inbox.md"

	override func setUpWithError() throws {
		continueAfterFailure = false
		guard env["PURIST_VAULT"] != nil else { throw XCTSkip("Run scripts/ios-test.mjs") }
		XCTAssertEqual(control("reset"), "ok")
		start = notes()
		launch(reset: true)
	}
	override func tearDown() { if env["PURIST_VAULT"] != nil { app.terminate(); control("mode/ok") } }

	// MARK: The app

	func launch(reset: Bool = false, server: Bool = true) {
		app.launchEnvironment = ["PURIST_STILL": "1"]
		if reset { app.launchEnvironment["PURIST_RESET"] = "1" }
		if server { app.launchEnvironment["PURIST_SERVER"] = self.server; app.launchEnvironment["PURIST_TOKEN"] = env["PURIST_TOKEN"] }
		app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
		app.launch()
	}
	var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
	func the(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
	func text(_ s: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", s, s)).firstMatch }
	func button(_ s: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label == %@", s)).firstMatch }
	@discardableResult func see(_ e: XCUIElement, _ seconds: Double = 8, line: UInt = #line) -> XCUIElement {
		if !e.waitForExistence(timeout: seconds) { shot("failed-\(name.filter(\.isLetter))"); XCTFail("Not there: \(e)", line: line) }
		return e
	}
	func gone(_ e: XCUIElement, _ seconds: Double = 8, line: UInt = #line) { XCTAssert(e.waitForNonExistence(timeout: seconds), "Still there: \(e)", line: line) }
	func tap(_ e: XCUIElement, line: UInt = #line) { see(e, line: line).tap() }
	func type(_ s: String, in e: XCUIElement, line: UInt = #line) { tap(e, line: line); e.typeText(s) }
	func replace(_ s: String, in e: XCUIElement, line: UInt = #line) {
		tap(e, line: line)
		let old = e.value as? String ?? ""
		e.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.9)).tap()
		e.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + s)
	}
	/// The row of a task.
	func row(_ title: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: "task").containing(NSPredicate(format: "label == %@", title)).firstMatch }
	/// Drags by a little over half a screen at a time, so that nothing is passed by.
	func scroll(to e: XCUIElement, sidebar: Bool = false, line: UInt = #line) {
		for i in 0..<30 where !(e.exists && e.isHittable) {
			let x = isPad && sidebar ? 0.15 : 0.5
			app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: i < 20 ? 0.5 : 0.2)).press(forDuration: 0.01, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: i < 20 ? 0.12 : 0.6)), withVelocity: 1500, thenHoldForDuration: 0.05)
		}
		see(e, line: line)
	}
	/// The search field of the sheet on top, not the sidebar's behind it.
	var sheetSearch: XCUIElement {
		let fields = app.searchFields.matching(NSPredicate(format: "placeholderValue == 'Search projects'"))
		see(fields.firstMatch)
		return fields.firstMatch
	}
	/// Goes to a list by searching, as a person would.
	func open(_ place: String, line: UInt = #line) {
		if isPad {
			if !app.searchFields.firstMatch.isHittable { tap(app.buttons["ToggleSidebar"].firstMatch, line: line) }
		} else { tap(app.tabBars.buttons["Home"], line: line); if !app.searchFields.firstMatch.waitForExistence(timeout: 1) { app.tabBars.buttons["Home"].tap() } }
		type(place, in: app.searchFields.firstMatch, line: line)
		tap(app.buttons.matching(identifier: "foundPlace").containing(NSPredicate(format: "label == %@", place)).firstMatch, line: line)
		see(app.navigationBars[place], line: line)
	}
	func shot(_ name: String) { if let f = env["PURIST_SHOTS"] { try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(f)/\(name).png")) } }

	// MARK: The notes and the server

	/// This group's notes, and its part of the Inbox.
	func notes() -> [String: String] {
		let root = env["PURIST_VAULT"]!
		var out: [String: String] = [:]
		for folder in ["4. Projects", "6. Lists"] { for f in (try? FileManager.default.contentsOfDirectory(atPath: "\(root)/\(folder)")) ?? [] where f.hasPrefix("\(Z) ") { out["\(folder)/\(f)"] = read("\(folder)/\(f)") } }
		var mine = false
		out[inbox] = read(inbox).components(separatedBy: "\n").filter { l in if !(l.first?.isWhitespace ?? false) { mine = l.contains("\(Z) ") }; return mine }.joined(separator: "\n")
		return out
	}
	func read(_ p: String) -> String { (try? String(contentsOfFile: "\(env["PURIST_VAULT"]!)/\(p)", encoding: .utf8)) ?? "" }
	func lines(_ p: String, _ has: String) -> [String] { read(p).components(separatedBy: "\n").filter { $0.contains(has) } }
	func all(_ has: String) -> [String] { notes().values.flatMap { $0.components(separatedBy: "\n") }.filter { $0.contains(has) } }
	func until(_ what: String, _ seconds: Double = 12, line: UInt = #line, _ ok: () -> Bool) {
		let end = Date().addingTimeInterval(seconds)
		while !ok() { if Date() > end { shot("failed-\(name.filter(\.isLetter))"); XCTFail("Never happened: \(what)\n\(read(one))\n\(lines(inbox, "\(Z)"))", line: line); return }; Thread.sleep(forTimeInterval: 0.15) }
	}
	/// Waits for a line to be in a note exactly.
	func has(_ note: String, _ wanted: String, line: UInt = #line) { until("\(wanted) in \(note)", line: line) { read(note).components(separatedBy: "\n").contains(wanted) } }
	func undo(_ times: Int = 1, line: UInt = #line) {
		for _ in 0..<times { tap(the("listMenu"), line: line); tap(button("Undo"), line: line); Thread.sleep(forTimeInterval: 0.7) }
		until("every note as it was, byte for byte", line: line) { notes() == start }
	}
	@discardableResult func control(_ what: String, _ body: String = "") -> String {
		var r = URLRequest(url: URL(string: "\(server)/__/\(what)")!), out = ""
		r.httpMethod = "POST"; r.httpBody = Data(body.utf8); r.timeoutInterval = 30
		let done = expectation(description: what)
		URLSession.shared.dataTask(with: r) { d, _, e in out = d.flatMap { String(data: $0, encoding: .utf8) } ?? "\(e as Any)"; done.fulfill() }.resume()
		wait(for: [done], timeout: 35)
		return out
	}
	var sent: [[String: String]] { (try? JSONDecoder().decode([[String: String]].self, from: Data(control("log").utf8))) ?? [] }
	static func day(_ n: Int) -> String {
		let d = Calendar.current.date(byAdding: .day, value: n, to: Date())!, f = DateFormatter()
		f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
		return f.string(from: d)
	}
	func day(_ n: Int) -> String { Self.day(n) }
}

final class Reading: PuristTests {
	func testListsAndTriangles() {
		open("\(Z) One")
		see(row("\(Z) parent")); see(row("\(Z) last"))
		XCTAssertFalse(row("\(Z) child").exists)
		tap(the("disclosure"))
		see(row("\(Z) child")); see(text("a note"))
		shot("project")
		XCTAssertEqual(notes(), start)
	}
	func testSetUpByHand() {
		launch(reset: true, server: false)
		// The Keychain outlives a reset, so the address is what is missing.
		if isPad { if !the("settings").isHittable { tap(app.buttons["ToggleSidebar"].firstMatch) } }
		tap(the("settings"))
		type(server, in: the("serverAddress"))
		type("wrong-token", in: app.secureTextFields["serverToken"])
		tap(the("testConnection"))
		see(text("does not accept this token"))
		replace(env["PURIST_TOKEN"]!, in: app.secureTextFields["serverToken"])
		tap(the("testConnection"))
		see(text("Connected to “test-vault”"))
		shot("settings")
		tap(the("done"))
		open("\(Z) One"); see(row("\(Z) plain"))
	}
	func testSavedListsWithoutAServer() {
		open("\(Z) One"); see(row("\(Z) plain"))
		Thread.sleep(forTimeInterval: 1)
		app.terminate()
		control("mode/down")
		launch()
		open("\(Z) One"); see(row("\(Z) plain")); see(the("notice"))
		shot("offline")
		control("mode/ok")
		gone(the("notice"), 45)
	}
	func testTabBar() throws {
		try XCTSkipIf(isPad)
		tap(the("settings")); tap(the("tabBarSettings")); tap(the("addSlot"))
		type("\(Z) Two", in: app.searchFields.firstMatch)
		tap(the("pickSlot"))
		tap(app.navigationBars.buttons.firstMatch); tap(the("done"))
		tap(app.tabBars.buttons["\(Z) Two"]); see(row("\(Z) other"))
		shot("tabs")
		app.terminate(); launch()
		see(app.tabBars.buttons["\(Z) Two"])
	}
}
