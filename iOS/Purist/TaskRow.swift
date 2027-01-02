import PuristCore
import SwiftUI

enum RowText {
	/// Links become addresses that only this app opens, by their place in the text.
	static func parts(_ text: String, _ parts: [TextPart]?) -> AttributedString {
		var out = AttributedString()
		for (i, part) in (parts ?? [TextPart(kind: .text, value: text)]).enumerated() {
			var s = AttributedString(part.value)
			switch part.kind {
			case .text: break
			case .tag: s.foregroundColor = .secondary
			case .link, .url: s.link = URL(string: "purist-link:\(i)")
			}
			out += s
		}
		return out
	}

	static func details(_ details: [Detail]) -> Text {
		var out = Text(verbatim: "")
		for (i, d) in details.enumerated() {
			if i > 0 { out = out + Text(verbatim: "   ") }
			var piece = Text(verbatim: "")
			if let icon = d.icon { piece = Text(Image(systemName: icon.symbol)) + Text(verbatim: d.text.isEmpty ? "" : " ") }
			// A no-break space keeps a date on one line.
			piece = piece + Text(verbatim: d.text.count < 20 ? d.text.replacingOccurrences(of: " ", with: "\u{a0}") : d.text)
			if d.inherited { piece = piece.italic() }
			out = out + piece.foregroundStyle(d.icon == .flag ? Color.orange : Color.tone(d.tone))
		}
		return out
	}
}

/// Text from a task, with its links working.
struct TaskText: View {
	let text: String
	let parts: [TextPart]?
	let note: String
	var body: some View {
		Text(RowText.parts(text, parts)).environment(\.openURL, OpenURLAction { url in
			guard url.scheme == "purist-link", let i = Int(url.absoluteString.dropFirst("purist-link:".count)), let parts, parts.indices.contains(i) else { return .systemAction }
			AppModel.shared.open(parts[i], from: note)
			return .handled
		})
	}
}

struct NoteLines: View {
	let notes: [NoteLine]
	let path: String
	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			ForEach(notes, id: \.line) { n in
				HStack(alignment: .firstTextBaseline, spacing: 6) {
					Text(verbatim: "•").foregroundStyle(.tertiary).accessibilityHidden(true)
					TaskText(text: n.text, parts: n.parts, note: path).foregroundStyle(.secondary)
				}.padding(.leading, CGFloat(n.depth) * 14)
			}
		}.font(.footnote)
	}
}

/// One task: circle, title, details, and its notes when open.
struct TaskRow: View {
	let row: ListRow
	let today: String
	let onCircle: () -> Void
	let onToggle: () -> Void
	@ScaledMetric(relativeTo: .body) private var circle = 23.0
	@ScaledMetric(relativeTo: .body) private var indent = 22.0

	private var closed: Bool { row.standing == .completed || row.standing == .cancelled }
	private var symbol: String {
		switch row.standing {
		case .completed: "checkmark.circle.fill"
		case .cancelled: "xmark.circle.fill"
		default: row.task.status == "IN_PROGRESS" ? "circle.lefthalf.filled" : "circle"
		}
	}
	private var tint: Color {
		if closed { return .secondary }
		switch DueState(row.task.effectiveDue, today: today) {
		case .overdue: return .red
		case .today: return .dueSoon
		case nil: return .priority(row.task.priority)
		}
	}

	var body: some View {
		let details = row.details(today: today)
		HStack(alignment: .top, spacing: 10) {
			Button(action: onCircle) {
				Image(systemName: symbol).font(.system(size: circle)).foregroundStyle(tint).contentShape(.rect)
			}
			.buttonStyle(.borderless)
			.accessibilityLabel(closed ? "Reopen" : "Complete")
			.accessibilityIdentifier("circle")
			VStack(alignment: .leading, spacing: 3) {
				TaskText(text: row.task.text, parts: row.task.parts, note: row.task.ref.path)
					.strikethrough(closed).foregroundStyle(closed ? .secondary : .primary)
				if !details.isEmpty {
					RowText.details(details).font(.footnote)
						.accessibilityElement(children: .ignore).accessibilityAddTraits(.isStaticText)
						.accessibilityLabel(details.map { $0.help ?? $0.text }.joined(separator: ", "))
				}
				if row.open, !row.task.notes.isEmpty { NoteLines(notes: row.task.notes, path: row.task.ref.path).padding(.top, 2) }
			}
			.opacity(row.standing == .left ? 0.55 : row.dimmed ? 0.5 : 1)
			.frame(maxWidth: .infinity, alignment: .leading)
			if row.canOpen {
				Button(action: onToggle) {
					Image(systemName: "chevron.right").rotationEffect(.degrees(row.open ? 90 : 0)).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 40).contentShape(.rect)
				}
				.buttonStyle(.borderless)
				.accessibilityLabel(row.open ? "Hide subtasks and notes" : "Show subtasks and notes")
				.accessibilityIdentifier("disclosure")
			}
		}
		.padding(.leading, CGFloat(row.depth) * indent)
		.contentShape(.rect)
	}
}

struct DueProjectRow: View {
	let due: DueProject
	let onToggle: () -> Void
	var body: some View {
		let count = due.project.openTasks ?? 0
		HStack(spacing: 10) {
			Label {
				VStack(alignment: .leading, spacing: 2) {
					Text(due.project.name).fontWeight(.semibold).foregroundStyle(due.late ? .red : .primary)
					Text("Project due" + (count > 0 ? " · \(count) \(count == 1 ? "task" : "tasks")" : "")).font(.footnote).foregroundStyle(.secondary)
				}
			} icon: { Image(systemName: "folder").foregroundStyle(due.late ? .red : .secondary) }
			Spacer(minLength: 0)
			if count > 0 {
				Button(action: onToggle) {
					Image(systemName: "chevron.right").rotationEffect(.degrees(due.open ? 90 : 0)).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 40).contentShape(.rect)
				}.buttonStyle(.borderless).accessibilityLabel(due.open ? "Hide its tasks" : "Show its tasks")
			}
		}.contentShape(.rect)
	}
}

/// A task being typed in its place in the list.
struct DraftRow: View {
	let row: NewRow
	let done: (String) -> Void
	@Environment(AppModel.self) private var model
	@State private var text = ""
	@State private var isSent = false
	@FocusState private var focused: Bool
	var body: some View {
		HStack(spacing: 10) {
			Image(systemName: "circle").font(.title3).foregroundStyle(.tertiary)
			TextField("New task", text: $text).focused($focused).submitLabel(.done).disabled(isSent).onSubmit(send)
				.onChange(of: text) { model.journal.set("new", text.isEmpty ? nil : .init(title: "New task", text: text)) }
				.onChange(of: focused) { _, now in if !now { send() } }
				.accessibilityIdentifier("newTaskField")
		}
		.padding(.leading, CGFloat(row.depth) * 22)
		.opacity(isSent ? 0.5 : 1)
		.task { try? await Task.sleep(for: .milliseconds(150)); focused = true }
	}
	private func send() {
		guard !isSent else { return }
		isSent = true
		done(text)
	}
}
