import Foundation

/// Somewhere a task can go.
public enum Destination: Codable, Hashable, Sendable {
	case inbox
	case project(path: String, name: String)
	case list(path: String, name: String)

	public var name: String {
		switch self {
		case .inbox: "Inbox"
		case .project(_, let name), .list(_, let name): name
		}
	}
	public var isList: Bool { if case .list = self { return true }; return false }
}

public struct Place: Hashable, Sendable {
	public var destination: Destination
	/// "On hold", "Someday" or "List", and the area for the rest.
	public var label: String
	public var dimmed: Bool
}

public enum PlaceSearch {
	static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

	/// How well a name fits: 0 starts with the text, 1 has a word that does, 2 has every word. Nil if any word is missing.
	static func quality(_ name: String, _ typed: String) -> Int? {
		let n = fold(name), t = fold(typed).trimmingCharacters(in: .whitespaces)
		let words = t.split(whereSeparator: \.isWhitespace)
		guard words.allSatisfy({ n.contains($0) }) else { return nil }
		if n.hasPrefix(t) { return 0 }
		let starts = n.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
		return words.allSatisfy { w in starts.contains { $0.hasPrefix(w) } } ? 1 : 2
	}

	/// Active and ongoing projects and lists, then on hold, then someday. Finished and dropped ones are never offered.
	/// Empty text gives everything, in the same order.
	public static func matches(_ typed: String, projects: [Project], lists: [(path: String, name: String)] = [], someday: Bool = true) -> [Place] {
		var found: [(tier: Int, quality: Int, place: Place)] = []
		for p in projects {
			let tier: Int
			switch p.kind {
			case .live: tier = 0
			case .onHold: tier = 2
			case .someday: tier = 3
			case .other: continue
			}
			guard someday || p.kind != .someday, let q = quality(p.name, typed) else { continue }
			let label = tier == 2 ? "On hold" : tier == 3 ? "Someday" : p.area ?? ""
			found.append((tier, q, Place(destination: .project(path: p.path, name: p.name), label: label, dimmed: tier >= 2)))
		}
		for l in lists {
			guard let q = quality(l.name, typed) else { continue }
			found.append((0, q, Place(destination: .list(path: l.path, name: l.name), label: "List", dimmed: false)))
		}
		return found.sorted { a, b in
			if a.tier != b.tier { return a.tier < b.tier }
			if a.quality != b.quality { return a.quality < b.quality }
			return a.place.destination.name.localizedStandardCompare(b.place.destination.name) == .orderedAscending
		}.map(\.place)
	}
}

/// Finishing a `#tag` being typed. Only tags under Purist's tag parent are offered; any other text is left alone.
public enum TagInput {
	/// The `#…` just before the cursor, and the tags that fit it.
	public static func suggestions(_ text: String, cursor: Int, known: [String]) -> (range: NSRange, tags: [String])? {
		let ns = text as NSString
		guard cursor <= ns.length else { return nil }
		var start = cursor
		while start > 0, !CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(ns.character(at: start - 1)) ?? "x") { start -= 1 }
		let word = ns.substring(with: NSRange(location: start, length: cursor - start))
		guard word.hasPrefix("#") else { return nil }
		// In the middle of a word there is nothing to finish.
		if cursor < ns.length, !CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(ns.character(at: cursor)) ?? "x") { return nil }
		let typed = PlaceSearch.fold(String(word.dropFirst()))
		let hits = known.filter { tag in
			let full = PlaceSearch.fold(String(tag.dropFirst()))
			let short = full.split(separator: "/", maxSplits: 1).last.map(String.init) ?? full
			return full != typed && (typed.isEmpty || short.hasPrefix(typed) || full.hasPrefix(typed))
		}
		return hits.isEmpty ? nil : (NSRange(location: start, length: cursor - start), hits)
	}
}
