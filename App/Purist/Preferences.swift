import Carbon.HIToolbox
import Foundation

/// This app's own settings. Folders, headings, statuses and the rest are Purist's, and come from the API.
@MainActor
final class Preferences: ObservableObject {
	private let defaults = UserDefaults.standard

	private func bool(_ key: String, _ standard: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? standard }

	var vault: String? {
		get { defaults.string(forKey: "vault") }
		set { objectWillChange.send(); defaults.set(newValue, forKey: "vault") }
	}
	/// Off until a person turns it on, except in the dev build, which only reaches the test vault. While off, no change is sent.
	var allowChanges: Bool {
		get { bool("allowChanges", AppConfig.isDev) }
		set { objectWillChange.send(); defaults.set(newValue, forKey: "allowChanges") }
	}
	/// Notes that quick add can put plain lines in.
	var listNotes: [String] {
		get { defaults.stringArray(forKey: "listNotes") ?? [] }
		set { objectWillChange.send(); defaults.set(newValue, forKey: "listNotes") }
	}
	var offerSomeday: Bool {
		get { bool("offerSomeday", true) }
		set { objectWillChange.send(); defaults.set(newValue, forKey: "offerSomeday") }
	}
	/// Nil means none. The macro keeps ⌘⇧Space until stage 7, so the dev build starts with another.
	var quickAddShortcut: Shortcut? {
		get {
			guard let data = defaults.data(forKey: "quickAddShortcut") else { return AppConfig.isDev ? Shortcut(kVK_Space, [.command, .option, .control]) : .commandShiftSpace }
			return try? JSONDecoder().decode(Shortcut?.self, from: data)
		}
		set { objectWillChange.send(); defaults.set(try? JSONEncoder().encode(newValue), forKey: "quickAddShortcut") }
	}
	var foldedSidebar: Set<String> {
		get { Set(defaults.stringArray(forKey: "foldedSidebar") ?? []) }
		set { defaults.set(newValue.sorted(), forKey: "foldedSidebar") }
	}
}
