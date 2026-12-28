import Foundation

/// The small line under a task's title, as pieces the window draws and tests can read.
public struct Detail: Hashable, Sendable {
	public enum Icon: String, Sendable { case due, inheritedDue, conflict, start, scheduled, recurrence, blocked, flag, crumb }
	public enum Tone: Sendable { case plain, overdue, today, warning }
	public var icon: Icon?
	public var text: String
	public var tone: Tone = .plain
	/// From what the task is part of, not its own. Shown in italics.
	public var inherited = false
	/// What VoiceOver says and the tooltip shows, when it is more than the text.
	public var help: String?
}

public enum DueState: Sendable {
	case overdue, today
	public init?(_ due: String?, today: String) {
		guard let due, due <= today else { return nil }
		self = due == today ? .today : .overdue
	}
}

extension ListRow {
	public func details(today: String, locale: Locale = .current) -> [Detail] {
		var out: [Detail] = []
		func day(_ d: String) -> String { Day.relative(d, today: today, locale: locale) }
		func tone(_ d: String?) -> Detail.Tone {
			switch DueState(d, today: today) {
			case .overdue: .overdue
			case .today: .today
			case nil: .plain
			}
		}
		var counts: [String] = []
		if !task.kids.isEmpty { counts.append("\(task.kids.count) subtask\(task.kids.count == 1 ? "" : "s")") }
		if !task.notes.isEmpty { counts.append("\(task.notes.count) note\(task.notes.count == 1 ? "" : "s")") }
		if !counts.isEmpty { out.append(Detail(icon: nil, text: counts.joined(separator: " · "))) }
		if task.priority != .none {
			out.append(Detail(icon: .flag, text: task.priority == .high ? "" : task.priority.title, help: "\(task.priority.title) priority"))
		}
		if let due = task.due {
			let help = task.dueConflict ? task.effectiveDue.map { "Due after what it is part of, which is due \(day($0))" } : nil
			out.append(Detail(icon: task.dueConflict ? .conflict : .due, text: day(due), tone: task.dueConflict ? .warning : tone(due), help: help ?? "Due \(day(due))"))
		}
		if let due = task.effectiveDue, due != task.due {
			out.append(Detail(icon: .inheritedDue, text: day(due), tone: tone(due), inherited: true, help: "Due date from what it is part of"))
		}
		if let start = task.start { out.append(Detail(icon: .start, text: day(start), help: "Starts \(day(start))")) }
		if let start = task.effectiveStart, start != task.start {
			out.append(Detail(icon: .start, text: day(start), inherited: true, help: "Start date from what it is part of"))
		}
		if let scheduled = task.scheduled { out.append(Detail(icon: .scheduled, text: day(scheduled), help: "Scheduled \(day(scheduled))")) }
		if let rule = task.recurrence { out.append(Detail(icon: .recurrence, text: "", help: rule)) }
		if task.blocked { out.append(Detail(icon: .blocked, text: "", help: "Blocked")) }
		if let crumb { out.append(Detail(icon: .crumb, text: crumb, help: "Under \(crumb)")) }
		if let source { out.append(Detail(icon: nil, text: source)) }
		return out
	}
}
