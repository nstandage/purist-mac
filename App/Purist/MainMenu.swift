import AppKit

@MainActor
enum MainMenu {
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
		menu("File", [
			item("Quick Add…", #selector(AppDelegate.quickAdd), "n"),
			item("New Window", #selector(AppDelegate.openWindow), "n", [.command, .option]), item("New Tab", #selector(AppDelegate.newWindowForTab(_:)), "t"), .separator(),
			item("Refresh", #selector(AppDelegate.refresh), "r"), .separator(), item("Close", #selector(NSWindow.performClose(_:)), "w"),
		])
		menu("Edit", [
			item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
			item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"),
			item("Select All", #selector(NSText.selectAll(_:)), "a"),
		])
		menu("View", [item("Toggle Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]), item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
		menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:))), .separator(), item("Needs Attention", #selector(AppDelegate.showAttention))])
		menu("Help", [])
		return main
	}
}
