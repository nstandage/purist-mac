import Foundation

/// Calendar days as `YYYY-MM-DD`, the form Purist uses. They sort as text.
public enum Day {
	private static let utc: Calendar = {
		var c = Calendar(identifier: .gregorian)
		c.timeZone = TimeZone(identifier: "UTC")!
		return c
	}()

	public static func today(_ now: Date = Date(), calendar: Calendar = .current) -> String {
		var local = Calendar(identifier: .gregorian)
		local.timeZone = calendar.timeZone
		let c = local.dateComponents([.year, .month, .day], from: now)
		return text(c.year!, c.month!, c.day!)
	}
	static func text(_ y: Int, _ m: Int, _ d: Int) -> String { String(format: "%04d-%02d-%02d", y, m, d) }

	/// The day as noon UTC, or nil if there is no such day.
	public static func date(_ day: String) -> Date? {
		let p = day.split(separator: "-", omittingEmptySubsequences: false).compactMap { Int($0) }
		guard p.count == 3, day.count == 10 else { return nil }
		return date(p[0], p[1], p[2])
	}
	static func date(_ y: Int, _ m: Int, _ d: Int) -> Date? {
		let c = DateComponents(year: y, month: m, day: d, hour: 12)
		guard let date = utc.date(from: c) else { return nil }
		let back = utc.dateComponents([.year, .month, .day], from: date)
		return back.year == y && back.month == m && back.day == d ? date : nil
	}
	public static func adding(_ count: Int, to day: String) -> String {
		guard let date = date(day), let moved = utc.date(byAdding: .day, value: count, to: date) else { return day }
		let c = utc.dateComponents([.year, .month, .day], from: moved)
		return text(c.year!, c.month!, c.day!)
	}
	/// 1 is Sunday.
	static func weekday(_ day: String) -> Int { date(day).map { utc.component(.weekday, from: $0) } ?? 1 }

	/// "Today", "Tomorrow", "Yesterday", or a short date, with the year when it is another one.
	public static func relative(_ day: String, today: String, locale: Locale = .current) -> String {
		if day == today { return "Today" }
		if day == adding(1, to: today) { return "Tomorrow" }
		if day == adding(-1, to: today) { return "Yesterday" }
		return short(day, today: today, locale: locale)
	}
	public static func short(_ day: String, today: String, weekday: Bool = false, locale: Locale = .current) -> String {
		guard let date = date(day) else { return day }
		let f = DateFormatter()
		f.locale = locale
		f.timeZone = TimeZone(identifier: "UTC")
		f.setLocalizedDateFormatFromTemplate((weekday ? "EEE" : "") + (day.prefix(4) == today.prefix(4) ? "MMMd" : "MMMdy"))
		return f.string(from: date)
	}
}
