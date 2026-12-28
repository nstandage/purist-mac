import AppKit
import PuristCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
	private(set) var windows: [MainWindowController] = []
	private var settingsWindow: NSWindow?

	func applicationWillFinishLaunching(_ notification: Notification) { NSApp.mainMenu = MainMenu.make() }

	func applicationDidFinishLaunching(_ notification: Notification) {
		#if DEV
		if DumpMode.runIfAsked() || PanelTest.runIfAsked() { return }
		#endif
		AppModel.shared.start()
		openWindow()
	}

	func applicationDidBecomeActive(_ notification: Notification) { AppModel.shared.store.refreshSoon(); AppModel.shared.outbox.run() }
	func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
	func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
	func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
		if !hasVisibleWindows { openWindow() }
		return true
	}

	private func make() -> MainWindowController {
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
	@objc func quickAdd() { AppModel.shared.panel.open() }
	@objc func showAttention() { AppModel.shared.attention.show() }
	@objc func refresh() { AppModel.shared.store.refreshSoon() }
}
