import PuristCore
import SwiftUI

/// A place in the tab bar.
struct Slot: Codable, Hashable, Identifiable {
	var route: Route
	/// What it was last called, to find it again if its note has moved.
	var name: String
	var id: Route { route }
	/// Shown until the first snapshot has been read.
	var symbol: String {
		switch route {
		case .inbox: "tray"
		case .upcoming: "calendar"
		case .project: "folder"
		default: Symbols.fallback
		}
	}
}

/// This device's own settings. What Purist works by comes from the server.
@MainActor @Observable
final class Preferences {
	static let most = 4
	@ObservationIgnored private let defaults = UserDefaults.standard
	private(set) var slots: [Slot]
	/// Notes that quick add can put plain lines in.
	var listNotes: [String] { didSet { defaults.set(listNotes, forKey: "listNotes") } }
	var offerSomeday: Bool { didSet { defaults.set(offerSomeday, forKey: "offerSomeday") } }
	/// Nil means Purist's active status.
	var newProjectStatus: String? { didSet { defaults.set(newProjectStatus, forKey: "newProjectStatus") } }
	var newProjectSequential: Bool { didSet { defaults.set(newProjectSequential, forKey: "newProjectSequential") } }
	/// What the vault is called on this device, when it differs from the server's.
	var vaultName: String? { didSet { defaults.set(vaultName, forKey: "vaultName") } }
	var folded: Set<String> { didSet { defaults.set(folded.sorted(), forKey: "folded") } }

	init() {
		slots = defaults.data(forKey: "slots").flatMap { try? JSONDecoder().decode([Slot].self, from: $0) } ?? [Slot(route: .inbox, name: "Inbox"), Slot(route: .upcoming, name: "Upcoming")]
		listNotes = defaults.stringArray(forKey: "listNotes") ?? []
		offerSomeday = defaults.object(forKey: "offerSomeday") as? Bool ?? true
		newProjectStatus = defaults.string(forKey: "newProjectStatus")
		newProjectSequential = defaults.object(forKey: "newProjectSequential") as? Bool ?? true
		vaultName = defaults.string(forKey: "vaultName")
		folded = Set(defaults.stringArray(forKey: "folded") ?? [])
	}
	func set(_ new: [Slot]) {
		slots = Array(new.prefix(Self.most))
		defaults.set(try? JSONEncoder().encode(slots), forKey: "slots")
	}
	func renamed(_ old: String, _ new: String) {
		set(slots.map { $0.route == .project(old) ? Slot(route: .project(new), name: ((new as NSString).lastPathComponent as NSString).deletingPathExtension) : $0 })
	}
	/// Follows a project that was renamed or moved somewhere else.
	func follow(_ old: Snapshot, _ now: Snapshot) {
		for slot in slots {
			guard case .project(let path) = slot.route, now.project(path) == nil else { continue }
			if let to = now.renamed(path, from: old, name: slot.name) { renamed(path, to) }
		}
	}
	func isFolded(_ id: SidebarItem.ID) -> Binding<Bool> {
		Binding { self.folded.contains(id.saved) } set: { if $0 { self.folded.insert(id.saved) } else { self.folded.remove(id.saved) } }
	}
}

extension Snapshot {
	/// What a place is called, and its symbol. Nil when it is gone.
	func place(_ route: Route) -> (name: String, symbol: String)? {
		switch route {
		case .inbox: ("Inbox", "tray")
		case .upcoming: ("Upcoming", "calendar")
		case .perspective(let id): perspectives.first { $0.id == id }.map { ($0.name, Icon.name(lucide: $0.icon)) }
		case .project(let path): project(path).map { ($0.name, "folder") }
		// A tag nobody uses now is still a tag.
		case .tag(let tag):
			tags.first { $0.tag.lowercased() == tag.lowercased() }.map { ($0.name, "tag") }
				?? (knownTags.contains { $0.lowercased() == tag.lowercased() } ? (tag, "tag") : nil)
		}
	}
}

enum Icon {
	static func name(lucide: String) -> String {
		let name = Symbols.name(lucide: lucide)
		return UIImage(systemName: name) == nil ? Symbols.fallback : name
	}
}

extension Color {
	/// Yellow that can be read as text in light mode too, as on the Mac.
	static let dueSoon = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .systemYellow : .systemOrange })
	static func tone(_ t: Detail.Tone) -> Color {
		switch t {
		case .plain: .secondary
		case .overdue: .red
		case .today: .dueSoon
		case .warning: .orange
		}
	}
	static func priority(_ p: Priority) -> Color {
		switch p {
		case .highest: .red
		case .high: .orange
		case .medium: .dueSoon
		case .none: .secondary
		case .low: .blue
		case .lowest: .gray
		}
	}
}
