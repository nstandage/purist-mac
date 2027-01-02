#if DEV
import AppKit
import PuristCore
import SwiftUI

/// Drives a real main window that is never shown, with made-up key events. For scripts/window-test.mjs.
///   "Purist Dev" --window <steps.json>
@MainActor
enum WindowTest {
	private static var alerts: [String] = []
	private static var yes = true, opened: [String] = []

	static func runIfAsked() -> Bool {
		guard let steps = DumpMode.value("--window") else { return false }
		NSApp.setActivationPolicy(.prohibited)
		let model = AppModel.shared
		model.attention.quiet = true
		model.preparePanel()
		PerspectiveEditor.shared.showsWindow = false
		model.opened = { opened.append($0) }
		Alerts.answer = { alerts.append("\($0) \($1)"); return yes }
		let c = (NSApp.delegate as! AppDelegate).make()
		Task {
			await model.store.refresh()
			model.outbox.run()
			let list = try! JSONDecoder().decode([[String]].self, from: Data(contentsOf: URL(fileURLWithPath: steps)))
			for step in list { await run(step, c) }
			await model.actions.settled()
			exit(0)
		}
		return true
	}

	private static func run(_ s: [String], _ c: MainWindowController) async {
		let w = c.window!
		switch s[0] {
		case "go":
			switch s[1] {
			case "inbox": c.go(.inbox)
			case "upcoming": c.go(.upcoming)
			case "tag": c.go(.tag(s[2]))
			case "perspective": c.go(.perspective(s[2]))
			default: c.go(.project(s[2]))
			}
		case "select":
			c.focusList()
			c.list.select(c.list.content.rows.filter { r in s.dropFirst().contains(r.task.text) }.map(\.id))
		case "key": PanelTest.send(s[1], to: w)
		case "run": c.run(Command(rawValue: s[1])!)
		case "type": PanelTest.type(s[1], in: w)
		case "palette": PanelTest.type(s[1], in: Palette.shared.window); PanelTest.send("return", to: Palette.shared.window)
		case "search": PanelTest.type(s[1], in: w)
		case "click":
			// The middle of a link's first or last line, or of the plain start of a title, as the mouse would.
			w.contentView?.layoutSubtreeIfNeeded()
			guard let i = c.list.content.items.firstIndex(where: { $0.row?.task.text == s[2] }), let cell = c.list.table.view(atColumn: 0, row: i, makeIfNecessary: true) as? TaskCell else { say(["missing": s[2]]); return }
			w.contentView?.layoutSubtreeIfNeeded()
			let label = s[1] == "note" ? cell.notes : cell.title
			let rects = label.links.first?.rects ?? []
			let spot: NSPoint = s[1] == "text" ? NSPoint(x: 8, y: 8) : s[1] == "end" ? NSPoint(x: rects.last!.midX, y: rects.last!.midY) : NSPoint(x: rects.first!.midX, y: rects.first!.midY)
			let at = label.convert(spot, to: nil)
			MainWindow.clicksForTests = true
			defer { MainWindow.clicksForTests = false }
			for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
				NSApp.postEvent(NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
			}
			try? await Task.sleep(nanoseconds: 400_000_000)
		case "leave": NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: w)
		case "clickTitle":
			let at = c.titleBar.convert(NSPoint(x: 40, y: c.titleBar.bounds.midY), to: nil)
			(w.contentView?.superview?.hitTest(at) as? TitleBar)?.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: at, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
		case "clickEmpty":
			// Below the last row, sent straight to the view that is there.
			w.contentView?.layoutSubtreeIfNeeded()
			let visible = c.list.table.visibleRect
			let empty = c.list.table.convert(NSPoint(x: visible.midX, y: visible.maxY - 10), to: nil)
			func mouse(_ kind: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: kind, location: empty, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
			NSApp.postEvent(mouse(.leftMouseUp), atStart: false)
			w.contentView?.superview?.hitTest(empty)?.mouseDown(with: mouse(.leftMouseDown))
		case "upcomingMenu":
			let menu = c.upcomingItem.menu
			if s.count > 1 { menu.performActionForItem(at: 0) }
			for i in menu.items { _ = c.validateMenuItem(i) }
			say(["shown": !c.upcomingItem.isHidden, "items": menu.items.map { "\($0.title)\($0.state == .on ? " on" : "")" }])
		case "narrow": w.setContentSize(NSSize(width: Double(s[1])!, height: 500))
		case "banner": c.flash(s[1])
		case "settle":
			await AppModel.shared.actions.settled()
			// Callbacks and redraws that follow.
			try? await Task.sleep(nanoseconds: 30_000_000)
		case "wait": try? await Task.sleep(nanoseconds: UInt64(Double(s[1])! * 1_000_000_000))
		case "drain":
			let until = Date().addingTimeInterval(60)
			while !AppModel.shared.outbox.waiting.isEmpty, Date() < until { try? await Task.sleep(nanoseconds: 50_000_000) }
		case "mark": FileManager.default.createFile(atPath: s[1], contents: nil)
		case "until": while !FileManager.default.fileExists(atPath: s[1]) { try? await Task.sleep(nanoseconds: 10_000_000) }
		case "inspect": c.inspector.focus(["due": c.inspector.due, "start": c.inspector.start, "name": c.inspector.name][s[1]]!)
		case "day": c.inspector.dayButtons.first { $0.field.name == s[1] }!.press(s[2])
		case "popover":
			// The real one, which needs a window on screen. Keys go to it as they would.
			w.orderFrontRegardless()
			c.inspector.dayButtons.first { $0.field.name == s[1] }!.calendar.performClick(nil)
			try? await Task.sleep(nanoseconds: 500_000_000)
			let shown = c.inspector.popover?.isShown == true, inside = c.inspector.popover?.contentViewController?.view.window
			say(["popover": shown, "keyboard": inside?.firstResponder is CalendarView])
			if let inside { for k in s.dropFirst(2) { PanelTest.send(k, to: inside) } }
			let sent = Date()
			while c.inspector.popover?.isShown == true, Date().timeIntervalSince(sent) < 3 { try? await Task.sleep(nanoseconds: 50_000_000) }
			say(["popoverAfter": c.inspector.popover?.isShown == true, "took": Date().timeIntervalSince(sent), "visible": inside?.isVisible == true])
			w.orderOut(nil)
		case "calendar":
			let view = c.inspector.makeCalendar(c.inspector.dayButtons.first { $0.field.name == s[1] }!.field)
			if s[2] == "picture" {
				view.frame.size = view.fittingSize
				let f = NSWindow(contentRect: view.frame, styleMask: [], backing: .buffered, defer: true)
				f.isReleasedWhenClosed = false
				f.contentView = view
				view.layoutSubtreeIfNeeded()
				guard let frame = view.superview, let bitmap = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
				frame.cacheDisplay(in: frame.bounds, to: bitmap)
				try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: s[3]))
			} else { view.click(s[2]) }
		case "no": yes = false
		case "yes": yes = true
		case "drop":
			// As a drop would: tasks named in s[1], then before, after or under s[2].
			let id = { (t: String) in c.list.content.rows.first { $0.task.text == t }!.id.task }
			let spot: Spot = switch s[2] { case "before": .before(id(s[3])); case "after": .after(id(s[3])); default: .under(id(s[3])) }
			c.list.onDrop?([id(s[1])], spot)
		case "sidebar":
			c.focusSidebar()
			c.sidebar.select(.project(s[1]))
		case "sidebarArea":
			c.focusSidebar()
			c.sidebar.selectArea(s[1])
		case "dropProject":
			// Onto a project or an area, or among its children.
			let node = s[2] == "area" ? c.sidebar.node(.area(s[3])) : c.sidebar.node(.route(.project(s[3])))
			guard let node, let d = c.sidebar.drop(s[1], on: node, at: Int(s[4])!) else { say(["refused": true]); return }
			AppModel.shared.projects.update(s[1], d.changes, place: d.place)
		case "say":
			w.contentView?.layoutSubtreeIfNeeded()
			let focus = (w.firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : $0 } ?? w.firstResponder as? NSView
			say(["opened": opened, "clicked": (w as? MainWindow)?.pressed.map { "\(type(of: $0))" } ?? "", "heading": c.titleBar.text, "titleSelected": c.titleBar.isSelected, "emptyInspector": c.inspector.subject == .nothing, "found": c.searchBox.suggestions.items.map(\.title), "searching": c.searchBox.field.stringValue, "title": w.title, "focus": focus?.accessibilityLabel() ?? "", "alerts": alerts, "rows": c.list.content.items.map(line), "selected": c.list.selectedRows.map(\.task.text),
				"inspector": ["title": c.inspector.name.stringValue, "due": c.inspector.due.stringValue, "duePlaceholder": c.inspector.due.placeholderString ?? "", "note": c.inspector.note.string, "place": c.inspector.place.title, "status": c.inspector.status.titleOfSelectedItem ?? ""],
				"undo": AppModel.shared.actions.undoSteps.map(\.label), "attention": AppModel.shared.outbox.attention.map { [$0.title, $0.reason ?? ""] }, "waiting": AppModel.shared.outbox.waiting.map(\.title), "startDay": AppModel.shared.store.snapshot?.settings.showOnStartDay ?? false, "favorites": AppModel.shared.store.snapshot?.favorites.map(\.name) ?? [], "perspectives": AppModel.shared.store.snapshot?.perspectives.map(\.name) ?? []])
			alerts = []
			opened = []
		case "picture":
			guard let view = w.contentView?.superview else { return }
			view.layoutSubtreeIfNeeded()
			guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
			view.cacheDisplay(in: view.bounds, to: bitmap)
			try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: s[1]))
		case "process":
			let p = AppModel.shared.processInbox
			switch s[1] {
			case "key": PanelTest.send(s[2], to: p.window)
			case "type": PanelTest.type(s[2], in: p.window)
			case "title": p.window.makeFirstResponder(p.name); p.name.currentEditor()?.selectAll(nil)
			case "until":
				// Skips to a task, as a person would.
				for _ in 0..<500 { if p.current.flatMap(AppModel.shared.actions.task)?.text == s[2] { break }; p.run(.skip) }
			case "picture":
				guard let view = p.window.contentView?.superview else { return }
				view.layoutSubtreeIfNeeded()
				guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
				view.cacheDisplay(in: view.bounds, to: bitmap)
				try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: s[2]))
			default:
				let focus = (p.window.firstResponder as? NSTextView)?.delegate as? NSView
				say(["process": p.name.stringValue, "count": p.count.stringValue, "left": p.queue.count, "children": p.children.stringValue, "choices": p.choices.map(\.title), "focus": focus?.accessibilityLabel() ?? "", "due": p.due.stringValue, "alerts": alerts])
			}
		case "form":
			// The SwiftUI forms, laid out in a window that is not shown.
			let root: AnyView = switch s[1] {
			case "general": AnyView(SettingsView(preferences: AppModel.shared.preferences))
			case "keys": AnyView(KeysView(preferences: AppModel.shared.preferences).frame(width: 600, height: 700))
			default: AnyView(PerspectiveForm(editor: .shared).frame(width: 560, height: 700))
			}
			let f = NSWindow(contentViewController: NSHostingController(rootView: root))
			f.isReleasedWhenClosed = false
			try? await Task.sleep(nanoseconds: 700_000_000)
			guard let view = f.contentView?.superview, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
			view.layoutSubtreeIfNeeded()
			view.cacheDisplay(in: view.bounds, to: bitmap)
			try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: s[2]))
		case "projectNamed":
			// Answers the new-project form.
			ProjectForm.answer = { a in var a = a; if s[1] != "" { a.name = s[1] }; a.area = s.count > 2 ? s[2] : nil; return a }
		case "startDay": c.toggleStartDay(nil)
		case "turnIntoProject": c.turnIntoProject()
		case "favorite": AppModel.shared.lists.toggle(Favorite(c.route)!)
		case "favoriteAt": AppModel.shared.lists.place(Favorite(c.route)!, at: Int(s[1])!)
		case "perspective":
			let e = PerspectiveEditor.shared
			switch s[1] {
			case "new": e.open(nil)
			case "edit": c.editPerspective(nil)
			case "name": e.draft.name = s[2]
			case "query": e.draft.query = s[2]
			case "group": e.draft.groupBy = s[2]
			case "save": e.save()
			case "delete": e.delete()
			default: say(["preview": e.preview, "error": e.hasError, "problem": e.problem ?? "", "name": e.draft.name])
			}
		case "menu":
			// What right-clicking a sidebar item offers.
			let route: Route = s[1] == "project" ? .project(s[2]) : s[1] == "tag" ? .tag(s[2]) : .perspective(s[2])
			say(["menu": c.sidebar.node(.route(route)).flatMap { c.menuForSidebar($0) }?.items.map(\.title) ?? []])
		case "die": kill(getpid(), SIGKILL)
		default: fatalError("Unknown step \(s)")
		}
	}
	private static func line(_ i: ListItem) -> String {
		switch i {
		case .header(_, let t): "# \(t)"
		case .nothing: "nothing"
		case .draft: "draft"
		case .dueProject(let d): "[\(d.project.name)]"
		case .row(let r): String(repeating: "> ", count: r.depth) + r.task.text + (r.standing == .listed ? "" : " (\(r.standing))")
		}
	}
	private static func say(_ value: [String: Any]) { PanelTest.say(value) }
}
#endif
