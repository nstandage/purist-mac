import AppKit
import PuristCore
import ServiceManagement

@MainActor
enum LoginItem {
	static var isOn: Bool { SMAppService.mainApp.status == .enabled }
	static func set(_ on: Bool) {
		do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {
			Alerts.show("That could not be changed", error.localizedDescription)
		}
		if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
	}
}

/// The optional menu bar item: quick add, and jumps to projects and perspectives.
@MainActor
final class MenuBar: NSObject, NSMenuDelegate {
	private var item: NSStatusItem?

	func refresh() {
		guard AppModel.shared.preferences.menuBarItem else {
			if let item { NSStatusBar.system.removeStatusItem(item) }
			item = nil
			return
		}
		guard item == nil else { return }
		let new = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
		new.button?.image = Icons.symbol("checkmark.circle", "Purist")
		let menu = NSMenu()
		menu.delegate = self
		new.menu = menu
		item = new
	}

	func menuNeedsUpdate(_ menu: NSMenu) {
		menu.removeAllItems()
		menu.addItem(withTitle: "Quick Add…", action: #selector(AppDelegate.quickAdd), keyEquivalent: "")
		menu.addItem(withTitle: "Open Purist", action: #selector(AppDelegate.bringForward), keyEquivalent: "")
		guard let s = AppModel.shared.store.snapshot else { return }
		func place(_ title: String, _ route: Route) -> NSMenuItem {
			let i = NSMenuItem(title: title, action: #selector(go(_:)), keyEquivalent: "")
			i.target = self
			i.representedObject = try? JSONEncoder().encode(route)
			return i
		}
		menu.addItem(.separator())
		menu.addItem(place("Inbox", .inbox))
		menu.addItem(place("Upcoming", .upcoming))
		if !s.perspectives.isEmpty { menu.addItem(.sectionHeader(title: "Perspectives")) }
		for p in s.perspectives { menu.addItem(place(p.name, .perspective(p.id))) }
		if !s.projectGroups.isEmpty { menu.addItem(.sectionHeader(title: "Projects")) }
		for g in s.projectGroups {
			let area = NSMenuItem(title: g.area ?? "No area", action: nil, keyEquivalent: ""), sub = NSMenu()
			for r in g.rows {
				let i = place(s.project(r.path)?.name ?? r.path, .project(r.path))
				i.indentationLevel = r.depth
				sub.addItem(i)
			}
			area.submenu = sub
			menu.addItem(area)
		}
	}
	@objc private func go(_ item: NSMenuItem) {
		guard let route = (item.representedObject as? Data).flatMap({ try? JSONDecoder().decode(Route.self, from: $0) }) else { return }
		(NSApp.delegate as? AppDelegate)?.bringForward()
		AppModel.shared.window?.go(route)
	}
}
