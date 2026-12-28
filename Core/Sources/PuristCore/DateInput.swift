import Foundation

/// A typed date. Ported from `parseDate` in the Keyboard Maestro macro, and accepts exactly what it does.
public enum DateInput: Hashable, Sendable {
	case none
	case day(String)
	case unreadable

	public var day: String? { if case .day(let d) = self { return d }; return nil }

	public init(_ text: String, today: String) {
		let s = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		if s.isEmpty { self = .none; return }
		self = Self.parse(s, today).map(DateInput.day) ?? .unreadable
	}

	private static func parse(_ s: String, _ today: String) -> String? {
		if s == "today" || s == "tod" { return today }
		if s == "tomorrow" || s == "tom" { return Day.adding(1, to: today) }
		// "+3", "3d", "2w" and "+2w". A bare number is not a date.
		if let m = s.wholeMatch(of: #/(\+?)([0-9]+)\s*([dw])?/#) {
			guard !m.1.isEmpty || m.3 != nil, let n = Int(m.2), n < 100_000 else { return nil }
			return Day.adding(m.3 == "w" ? n * 7 : n, to: today)
		}
		// The next one: today's own weekday means a week from now.
		let days = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
		if s.count >= 3, let i = days.firstIndex(where: { $0.hasPrefix(s) }) {
			let ahead = (i + 1 - Day.weekday(today) + 7) % 7
			return Day.adding(ahead == 0 ? 7 : ahead, to: today)
		}
		if let m = s.wholeMatch(of: #/([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})/#) { return exact(Int(m.1)!, Int(m.2)!, Int(m.3)!) }
		if let m = s.wholeMatch(of: #/([0-9]{1,2})/([0-9]{1,2})/#) { return upcoming(Int(m.1)!, Int(m.2)!, today) }
		let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
		if let m = s.wholeMatch(of: #/([a-z]{3,9})\.?\s*([0-9]{1,2})/#), let month = months.firstIndex(of: String(m.1.prefix(3))) {
			return upcoming(month + 1, Int(m.2)!, today)
		}
		return nil
	}
	private static func exact(_ y: Int, _ m: Int, _ d: Int) -> String? { Day.date(y, m, d) == nil ? nil : Day.text(y, m, d) }
	/// This year, or next if it has passed.
	private static func upcoming(_ m: Int, _ d: Int, _ today: String) -> String? {
		let year = Int(today.prefix(4))!
		guard let r = exact(year, m, d) else { return nil }
		return r < today ? exact(year + 1, m, d) : r
	}
}
