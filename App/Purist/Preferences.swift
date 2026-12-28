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
	/// Off until a person turns it on. While off, every request says `readOnly`.
	var allowChanges: Bool {
		get { bool("allowChanges", false) }
		set { objectWillChange.send(); defaults.set(newValue, forKey: "allowChanges") }
	}
	var foldedSidebar: Set<String> {
		get { Set(defaults.stringArray(forKey: "foldedSidebar") ?? []) }
		set { defaults.set(newValue.sorted(), forKey: "foldedSidebar") }
	}
}
