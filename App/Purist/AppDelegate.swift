import AppKit
import PuristCore
#if !DEV
import Sparkle
#endif
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
	private(set) var windows: [MainWindowController] = []
	private var settingsWindow: NSWindow?
	#if !DEV
	/// Checks GitHub for a newer release. Purist Dev never updates itself.
	let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
	#endif

	func applicationWillFinishLaunching(_ notification: Notification) {
		// Curly quotes and long dashes would break queries and change what goes in notes.
		for key in ["NSAutomaticQuoteSubstitutionEnabled", "NSAutomaticDashSubstitutionEnabled"] { UserDefaults.standard.set(false, forKey: key) }
		NSApp.mainMenu = MainMenu.make()
	}

	func applicationDidFinishLaunching(_ notification: Notification) {
		#if DEV
		if DumpMode.runIfAsked() || PanelTest.runIfAsked() || WindowTest.runIfAsked() { return }
		#endif
		AppModel.shared.start()
		openWindow()
	}

	func applicationDidBecomeActive(_ notification: Notification) { AppModel.shared.store.refreshSoon(); AppModel.shared.outbox.run() }
	func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
	func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
		if !hasVisibleWindows { openWindow() }
		return true
	}

	func make() -> MainWindowController {
		let c = MainWindowController()
		c.onClose = { [weak self] closed in self?.windows.removeAll { $0 === closed } }
		windows.append(c)
		return c
	}
	@objc func openWindow() { make().showWindow(nil) }
	@objc func newWindowForTab(_ sender: Any?) {
		let current = NSApp.mainWindow
		let c = make()
		guard let window = c.window else { return }
		if let current { current.addTabbedWindow(window, ordered: .above) }
		window.makeKeyAndOrderFront(nil)
	}

	@objc func showSettings() {
		if settingsWindow == nil {
			let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(preferences: AppModel.shared.preferences)))
			w.title = "Settings"
			w.styleMask = [.titled, .closable]
			w.isReleasedWhenClosed = false
			w.center()
			settingsWindow = w
		}
		settingsWindow?.makeKeyAndOrderFront(nil)
		NSApp.activate()
	}
	@objc func runCommand(_ item: NSMenuItem) {
		guard let c = (item.representedObject as? String).flatMap(Command.init), let window = AppModel.shared.window else { return }
		window.window?.makeKeyAndOrderFront(nil)
		window.run(c)
	}
	@objc func undoChange(_ sender: Any?) {
		if NSApp.keyWindow?.firstResponder is NSText { NSApp.sendAction(Selector(("undo:")), to: nil, from: sender) } else { AppModel.shared.actions.undo() }
	}
	func validateMenuItem(_ item: NSMenuItem) -> Bool {
		if item.action == #selector(undoChange) {
			let typing = NSApp.keyWindow?.firstResponder is NSText
			item.title = typing ? "Undo" : AppModel.shared.actions.undoSteps.last.map { "Undo \($0.label)" } ?? "Undo"
			return typing || !AppModel.shared.actions.undoSteps.isEmpty
		}
		guard item.action == #selector(runCommand), let c = (item.representedObject as? String).flatMap(Command.init) else { return true }
		return AppModel.shared.window?.canRun(c) ?? false
	}
	/// Shows the main window, from any app.
	@objc func bringForward() {
		if let w = windows.last?.window { w.makeKeyAndOrderFront(nil) } else { openWindow() }
		NSApp.activate()
	}
	@objc func quickAdd() { AppModel.shared.panel.open() }
	@objc func showAttention() { AppModel.shared.attention.show() }
	@objc func refresh() { AppModel.shared.store.refreshSoon() }
}
