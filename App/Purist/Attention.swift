import AppKit
import PuristCore
import SwiftUI
import UserNotifications

/// Tells a person about changes that did not go through: a Dock badge, a notification and a window.
@MainActor
final class Attention: NSObject, UNUserNotificationCenterDelegate {
	private var window: NSWindow?
	let list = AttentionList()
	/// Off while tests drive the app.
	var quiet = false
	private var outbox: Outbox { AppModel.shared.outbox }

	func start() { UNUserNotificationCenter.current().delegate = self }
	func askPermission() {
		guard !quiet else { return }
		UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
	}

	func refresh() {
		list.items = outbox.attention
		list.waiting = outbox.waiting
		list.reason = outbox.lastReason
		NSApp.dockTile.badgeLabel = list.items.isEmpty ? nil : String(list.items.count)
	}
	/// False when notifications are off for this app, which hides the Dock badge too.
	static func canNotify() async -> Bool {
		let s = await UNUserNotificationCenter.current().notificationSettings()
		return [.authorized, .provisional].contains(s.authorizationStatus) && s.alertSetting == .enabled && s.alertStyle != .none
	}
	func notify(_ item: OutboxItem) {
		guard !quiet else { return }
		// Without notifications the window itself appears, or a task from quick add could fail unseen.
		Task { if await !Self.canNotify() { window(orderedFront: true) } }
		let content = UNMutableNotificationContent()
		content.title = item.isUnknown ? "A change may not have been made" : "A change was not made"
		content.body = "\(item.title)\n\(item.reason ?? "")"
		content.sound = .default
		UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: item.id.uuidString, content: content, trigger: nil))
	}
	nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async { await MainActor.run { show() } }
	nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

	@objc func show() {
		window(orderedFront: false).makeKeyAndOrderFront(nil)
		NSApp.activate()
	}
	/// Ordered front, it is seen in any app and leaves the keyboard where it is.
	@discardableResult
	private func window(orderedFront: Bool) -> NSWindow {
		let shown: NSWindow
		if let window { shown = window } else {
			// A panel like quick add's: an ordinary window would not show over another app in full screen.
			let w = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
			w.contentViewController = NSHostingController(rootView: AttentionView(list: list))
			w.title = "Needs Attention"
			w.isFloatingPanel = true
			w.hidesOnDeactivate = false
			// It must not bring a hidden app back.
			w.canHide = false
			w.setContentSize(NSSize(width: 520, height: 380))
			w.isReleasedWhenClosed = false
			w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
			w.center()
			window = w
			shown = w
		}
		if orderedFront { shown.orderFrontRegardless() }
		return shown
	}
}

@MainActor
final class AttentionList: ObservableObject {
	@Published var items: [OutboxItem] = []
	@Published var waiting: [OutboxItem] = []
	@Published var reason = ""
	@Published var problem: String?

	func attempt(_ work: () throws -> Void) { do { try work(); problem = nil } catch { problem = "That could not be saved. \(error.localizedDescription)" } }
}

struct AttentionView: View {
	@ObservedObject var list: AttentionList
	@State private var checking: OutboxItem?
	@State private var discarding: OutboxItem?
	private var outbox: Outbox { AppModel.shared.outbox }

	var body: some View {
		Group {
			if list.items.isEmpty, list.waiting.isEmpty { Text("Nothing needs attention.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) } else {
				List {
					if let p = list.problem { Text(p).foregroundStyle(.red) }
					ForEach(list.items) { item in
						row(item) {
							Text(item.reason ?? "").foregroundStyle(.red)
							if item.isUnknown { Text("It may already be in your notes. Check before trying again.").foregroundStyle(.secondary) }
							HStack {
								Button("Try Again") { if item.isUnknown { checking = item } else { list.attempt { try outbox.sendAgain(item.id) } } }
								Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("\(item.title)\n\(item.detail)", forType: .string) }
								Button("Discard") { discarding = item }
							}
						}
					}
					if !list.waiting.isEmpty {
						Section(list.reason.isEmpty ? "Waiting to be sent" : "Waiting to be sent. \(list.reason)") { ForEach(list.waiting) { row($0) {} } }
					}
				}
			}
		}
		.frame(minWidth: 380, minHeight: 220)
		.confirmationDialog("Did you check that it isn’t already there?", isPresented: Binding(get: { checking != nil }, set: { if !$0 { checking = nil } }), presenting: checking) { item in
			Button("Try Again") { list.attempt { try outbox.sendAgain(item.id) } }
		} message: { Text("“\($0.title)” may have been saved the first time. Trying again could add it twice.") }
		.confirmationDialog("Discard this change?", isPresented: Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } }), presenting: discarding) { item in
			Button("Discard", role: .destructive) { list.attempt { try outbox.dismiss(item.id) } }
		} message: { Text("“\($0.title)” will not be sent, and its text will be gone.") }
	}
	private func row<Extra: View>(_ item: OutboxItem, @ViewBuilder _ extra: () -> Extra) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(item.title).fontWeight(.medium)
			if !item.detail.isEmpty { Text(item.detail).font(.callout).foregroundStyle(.secondary) }
			extra()
		}.textSelection(.enabled).padding(.vertical, 4)
	}
}
