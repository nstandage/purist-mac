import Foundation

/// A date as typed, and the day it meant when it was typed. "Tomorrow" must not move on if the panel is open past midnight.
public struct DateField: Codable, Hashable, Sendable {
	public private(set) var text = ""
	public private(set) var day: String?
	public init() {}
	public init(day: String?) { text = day ?? ""; self.day = day }
	public var isReadable: Bool { day != nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
	public mutating func type(_ new: String, today: String = Day.today()) {
		guard new != text else { return }
		text = new
		day = DateInput(new, today: today).day
	}
}

public struct Heading: Codable, Hashable, Sendable {
	public var level: Int
	public var title: String
	public var line: Int
	public init(level: Int, title: String, line: Int) { self.level = level; self.title = title; self.line = line }
}

/// One task (or list line) in the quick-add panel.
public struct Entry: Codable, Hashable, Sendable, Identifiable {
	public var id = UUID()
	public var text = ""
	public var destination = Destination.inbox
	/// What is in the project field, when it is not yet a choice.
	public var projectText = ""
	public var heading: Heading?
	public var start = DateField()
	public var due = DateField()
	public var scheduled = DateField()
	public var recurrence = ""
	public var note = ""
	public var priority = Priority.none
	public init() {}

	private func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
	/// Nothing worth keeping has been typed.
	public var isEmpty: Bool {
		trimmed(text).isEmpty && trimmed(projectText).isEmpty && destination == .inbox && start.text.isEmpty && due.text.isEmpty && scheduled.text.isEmpty
			&& trimmed(recurrence).isEmpty && trimmed(note).isEmpty && priority == .none
	}

	public enum Field: String, Codable, Sendable { case text, project, start, due, scheduled, recurrence, note }
	/// The first thing that stops this being saved.
	public var problem: (field: Field, message: String)? {
		if trimmed(text).isEmpty { return (.text, destination.isList ? "Type the text to add." : "The task needs some text.") }
		if !trimmed(projectText).isEmpty, trimmed(projectText) != destination.name { return (.project, "Choose a project from the list, or clear this for the Inbox.") }
		if destination.isList { return nil }
		for (field, date) in [(Field.start, start), (.due, due), (.scheduled, scheduled)] where !date.isReadable { return (field, "That is not a date.") }
		let rule = trimmed(recurrence)
		// The same characters Purist accepts. Tasks itself decides whether it is a rule.
		if !rule.isEmpty, rule.wholeMatch(of: #/[a-zA-Z0-9, !]+/#) == nil { return (.recurrence, "Use words like “every week” or “every month when done”.") }
		return nil
	}

	/// The call that adds this.
	public var request: (method: String, params: JSONValue) {
		if case .list(let path, _) = destination {
			var p: [String: JSONValue] = ["path": .string(path), "text": .string(trimmed(text))]
			if let heading { p["heading"] = ["level": .number(Double(heading.level)), "title": .string(heading.title), "line": .number(Double(heading.line))] }
			return ("lists.append", .object(p))
		}
		var fields: [String: JSONValue] = ["text": .string(text.split(whereSeparator: \.isWhitespace).joined(separator: " "))]
		for (key, value) in [("start", start.day), ("due", due.day), ("scheduled", scheduled.day), ("recurrence", trimmed(recurrence).isEmpty ? nil : trimmed(recurrence))] {
			if let value { fields[key] = .string(value) }
		}
		if priority != .none { fields["priority"] = .string(priority.rawValue) }
		var p: [String: JSONValue] = ["fields": .object(fields)]
		if case .project(let path, _) = destination { p["projectPath"] = .string(path) } else { p["projectPath"] = .null }
		if !trimmed(note).isEmpty { p["notes"] = .string(note) }
		return ("tasks.add", .object(p))
	}
}

/// Everything in the panel: the stack and the form. Saved as it changes, so nothing typed is lost.
public struct Draft: Codable, Hashable, Sendable {
	public private(set) var stack: [Entry] = []
	/// What the form shows.
	public var form = Entry()
	/// The stacked task being edited in the form, if any.
	public private(set) var editing: UUID?
	/// A new task that was being typed when a stacked one was opened.
	private var parked: Entry?
	public init() {}

	public var isEmpty: Bool { stack.isEmpty && form.isEmpty && (parked?.isEmpty ?? true) }

	/// How many there are besides the one in the form, or its place in the stack.
	public var others: Int { stack.count + (parked?.isEmpty == false ? 1 : 0) }

	/// ⇧↩: puts the form on the stack, or back in its place, and starts another.
	public mutating func commit() {
		guard form.problem == nil else { return }
		if let editing, let i = stack.firstIndex(where: { $0.id == editing }) { stack[i] = form } else { stack.append(form) }
		editing = nil
		form = parked ?? Entry()
		parked = nil
	}
	/// Opens a stacked task in the form. Whatever was in the form is kept.
	public mutating func edit(_ id: UUID) {
		guard let entry = stack.first(where: { $0.id == id }), id != editing else { return }
		if let editing, let i = stack.firstIndex(where: { $0.id == editing }) { stack[i] = form } else if !form.isEmpty { parked = form }
		editing = id
		form = entry
	}
	public mutating func remove(_ id: UUID) {
		stack.removeAll { $0.id == id }
		if editing == id {
			editing = nil
			form = parked ?? Entry()
			parked = nil
		}
	}
	/// Takes out entries that are already on their way, in case the app closed between queueing them and clearing the draft.
	public mutating func drop(_ sent: Set<UUID>) {
		stack.removeAll { sent.contains($0.id) }
		if let p = parked, sent.contains(p.id) { parked = nil }
		if sent.contains(form.id) {
			editing = nil
			form = parked ?? Entry()
			parked = nil
		}
	}
	/// Everything to add, in order, or the entry that can't be and why. An untouched form is left out.
	public func all() -> Result<[Entry], Problem> {
		var entries = stack
		if let editing, let i = entries.firstIndex(where: { $0.id == editing }) { entries[i] = form } else if !form.isEmpty || entries.isEmpty { entries.append(form) }
		if editing != nil, let parked, !parked.isEmpty { entries.append(parked) }
		for e in entries { if let p = e.problem { return .failure(Problem(entry: e.id, field: p.field, message: p.message)) } }
		return .success(entries)
	}
	/// Shows the entry with a problem in the form.
	public mutating func show(_ id: UUID) {
		if form.id == id { return }
		if parked?.id == id { let edited = form; if let editing, let i = stack.firstIndex(where: { $0.id == editing }) { stack[i] = edited }; form = parked!; parked = nil; editing = nil; return }
		edit(id)
	}
	public struct Problem: Error, Hashable, Sendable {
		public var entry: UUID
		public var field: Entry.Field
		public var message: String
		public init(entry: UUID, field: Entry.Field, message: String) { self.entry = entry; self.field = field; self.message = message }
	}
}

/// Keeps the draft, and the last one discarded, on disk.
public struct DraftFile: Sendable {
	private let current: URL, discarded: URL
	public init(folder: URL) {
		current = folder.appendingPathComponent("draft.json")
		discarded = folder.appendingPathComponent("discarded-draft.json")
	}
	private func read(_ url: URL) -> Draft? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Draft.self, from: $0) } }
	public func load() -> Draft { read(current) ?? Draft() }
	public func save(_ draft: Draft) throws {
		if draft.isEmpty { try? FileManager.default.removeItem(at: current) } else { try PrivateFile.write(JSONEncoder().encode(draft), to: current) }
	}
	/// Puts the draft aside, for ⌘Z the next time the panel opens.
	public func discard(_ draft: Draft) throws {
		try PrivateFile.write(JSONEncoder().encode(draft), to: discarded)
		try save(Draft())
	}
	public var hasDiscarded: Bool { read(discarded).map { !$0.isEmpty } ?? false }
	public func takeDiscarded() -> Draft? {
		guard let draft = read(discarded), !draft.isEmpty else { return nil }
		// Back in its place before the spare copy goes.
		guard (try? save(draft)) != nil else { return nil }
		try? FileManager.default.removeItem(at: discarded)
		return draft
	}
}
