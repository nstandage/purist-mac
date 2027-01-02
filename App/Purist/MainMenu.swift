import AppKit
#if !DEV
import Sparkle
#endif

@MainActor
enum MainMenu {
	/// A menu item for something with a shortcut. The window handles the key itself, so here it is only shown.
	static func item(_ c: Command, _ title: String? = nil) -> NSMenuItem {
		let i = NSMenuItem(title: title ?? c.title, action: #selector(AppDelegate.runCommand(_:)), keyEquivalent: "")
		i.representedObject = c.rawValue
		if let s = AppModel.shared.preferences.shortcuts(c).first { i.badge = NSMenuItemBadge(string: s.label) }
		return i
	}
	static func make() -> NSMenu {
		let main = NSMenu()
		func menu(_ title: String, _ items: [NSMenuItem]) {
			let m = NSMenu(title: title)
			items.forEach(m.addItem)
			let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
			holder.submenu = m
			main.addItem(holder)
			if title == "Window" { NSApp.windowsMenu = m }
			if title == "Help" { NSApp.helpMenu = m }
		}
		func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
			let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
			i.keyEquivalentModifierMask = mods
			return i
		}
		let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Purist"
		let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
		services.submenu = NSMenu(title: "Services")
		NSApp.servicesMenu = services.submenu
		menu(name, [
			item("About \(name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
			item("Settings…", #selector(AppDelegate.showSettings), ","), .separator(), services, .separator(),
			item("Hide \(name)", #selector(NSApplication.hide(_:)), "h"), item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
			item("Show All", #selector(NSApplication.unhideAllApplications(_:))), .separator(), item("Quit \(name)", #selector(NSApplication.terminate(_:)), "q"),
		])
		#if !DEV
		if let updater = (NSApp.delegate as? AppDelegate)?.updater, let appMenu = main.items.first?.submenu {
			let check = item("Check for Updates…", #selector(SPUStandardUpdaterController.checkForUpdates(_:)))
			check.target = updater
			appMenu.insertItem(check, at: 1)
		}
		#endif
		menu("File", [
			item("Quick Add…", #selector(AppDelegate.quickAdd)), Self.item(.newTask),
			item("New Window", #selector(AppDelegate.openWindow), "n", [.command, .option]), item("New Tab", #selector(AppDelegate.newWindowForTab(_:)), "t"), .separator(),
			item("Refresh", #selector(AppDelegate.refresh), "r"), .separator(), item("Close", #selector(NSWindow.performClose(_:)), "w"),
		])
		menu("Edit", [
			item("Undo", #selector(AppDelegate.undoChange(_:)), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
			item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"),
			item("Select All", #selector(NSText.selectAll(_:)), "a"),
		])
		menu("Task", [
			Self.item(.complete), Self.item(.skip), Self.item(.cancel), .separator(), Self.item(.editTitle), Self.item(.editNote), Self.item(.flag), Self.item(.priority), Self.item(.due), Self.item(.start), Self.item(.scheduled), Self.item(.recurrence),
			.separator(), Self.item(.move), Self.item(.goToProject), Self.item(.openInObsidian), .separator(), Self.item(.processInbox), .separator(), Self.item(.delete),
		])
		menu("Go", [Self.item(.inbox), Self.item(.upcoming), .separator(), Self.item(.jump), Self.item(.search)])
		menu("View", [Self.item(.cleanUp), Self.item(.inspector), .separator(), item("Add to Favorites", #selector(MainWindowController.toggleFavorite(_:))), item("Show Start Dates in Upcoming", #selector(MainWindowController.toggleStartDay(_:))), item("New Perspective…", #selector(MainWindowController.newPerspective(_:))), item("Edit Perspective…", #selector(MainWindowController.editPerspective(_:))), .separator(), item("Toggle Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]), item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
		menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:))), .separator(), item("Needs Attention", #selector(AppDelegate.showAttention))])
		menu("Help", [])
		return main
	}
}
