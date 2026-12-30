import AppKit
import PuristCore

/// Text whose links can be clicked, inside a table row.
final class LinkLabel: NSTextField {
	static let action = NSAttributedString.Key("purist.action")
	/// Kept here so a click runs it without holding closures in attributes.
	var perform: ((TextPart) -> Void)?
	private var pressed: TextPart?

	convenience init() {
		self.init(wrappingLabelWithString: "")
		isSelectable = false
		drawsBackground = false
		setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		setContentHuggingPriority(.defaultLow, for: .horizontal)
	}

	/// Where each link is, a rectangle for each line it is on.
	var links: [(part: TextPart, rects: [NSRect])] {
		let storage = NSTextStorage(attributedString: attributedStringValue)
		let layout = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: bounds.width, height: .greatestFiniteMagnitude))
		container.lineFragmentPadding = 2
		layout.addTextContainer(container)
		storage.addLayoutManager(layout)
		var out: [(part: TextPart, rects: [NSRect])] = []
		storage.enumerateAttribute(Self.action, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
			guard let part = value as? TextPart else { return }
			var rects: [NSRect] = []
			layout.enumerateEnclosingRects(forGlyphRange: layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil), withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in rects.append(rect) }
			out.append((part, rects))
		}
		return out
	}
	func link(at event: NSEvent) -> TextPart? {
		let point = convert(event.locationInWindow, from: nil)
		return links.first { $0.rects.contains { $0.insetBy(dx: -1, dy: -1).contains(point) } }?.part
	}
	override func resetCursorRects() { for r in links.flatMap(\.rects) { addCursorRect(r.intersection(bounds), cursor: .pointingHand) } }
	override func mouseDown(with event: NSEvent) {
		pressed = event.clickCount == 1 ? link(at: event) : nil
		if pressed == nil { super.mouseDown(with: event) }
	}
	override func mouseUp(with event: NSEvent) {
		guard let part = pressed else { return super.mouseUp(with: event) }
		pressed = nil
		if link(at: event) == part { perform?(part) }
	}
}

enum RowText {
	static func parts(_ text: String, _ parts: [TextPart]?, font: NSFont, color: NSColor) -> NSMutableAttributedString {
		let out = NSMutableAttributedString()
		for part in parts ?? [TextPart(kind: .text, value: text)] {
			var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
			switch part.kind {
			case .text: break
			case .tag: a[.foregroundColor] = NSColor.secondaryLabelColor
			case .link, .url:
				a[.foregroundColor] = NSColor.linkColor
				a[LinkLabel.action] = part
			}
			out.append(NSAttributedString(string: part.value, attributes: a))
		}
		return out
	}

	static func details(_ details: [Detail]) -> NSAttributedString {
		let out = NSMutableAttributedString()
		let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
		for (i, d) in details.enumerated() {
			if i > 0 { out.append(NSAttributedString(string: "    ", attributes: [.font: font])) }
			let color = d.icon == .flag ? NSColor.systemOrange : NSColor.tone(d.tone)
			var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
			if d.inherited { a[.font] = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask); a[.obliqueness] = 0.15 }
			if let help = d.help { a[.toolTip] = help }
			if let icon = d.icon {
				let attachment = NSTextAttachment()
				attachment.image = Icons.symbol(Icons.symbol(icon), d.help)
					.withSymbolConfiguration(.init(pointSize: 9.5, weight: .regular).applying(.init(paletteColors: [color])))
				let s = NSMutableAttributedString(attachment: attachment)
				s.addAttributes(a, range: NSRange(location: 0, length: s.length))
				out.append(s)
				if !d.text.isEmpty { out.append(NSAttributedString(string: " ", attributes: a)) }
			}
			out.append(NSAttributedString(string: d.text, attributes: a))
		}
		return out
	}
}

@MainActor
protocol TaskCellOwner: AnyObject {
	func toggleOpen(_ id: RowID)
	func toggleDone(_ id: RowID)
}

/// One task: triangle, checkbox, title, details, and its notes when open.
final class TaskCell: NSTableCellView {
	static let id = NSUserInterfaceItemIdentifier("task")
	weak var owner: TaskCellOwner?
	private(set) var row: ListRow?
	private let triangle = NSButton()
	private let check = NSButton()
	let title = LinkLabel()
	private let details = LinkLabel()
	let notes = LinkLabel()
	private let stack = NSStackView()
	private var indent: NSLayoutConstraint!
	private(set) var editor: InlineField?

	/// Puts a field in place of the title.
	func edit(_ field: InlineField) {
		stopEditing()
		editor = field
		stack.insertArrangedSubview(field, at: 0)
		field.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
		title.isHidden = true
	}
	func stopEditing() {
		editor?.removeFromSuperview()
		editor = nil
		title.isHidden = false
	}
	override func prepareForReuse() { super.prepareForReuse(); stopEditing() }

	override init(frame: NSRect) {
		super.init(frame: frame)
		identifier = Self.id
		for b in [triangle, check] {
			b.isBordered = false
			b.imagePosition = .imageOnly
			b.setButtonType(.momentaryChange)
			b.target = self
			b.refusesFirstResponder = true
			b.translatesAutoresizingMaskIntoConstraints = false
			addSubview(b)
		}
		triangle.action = #selector(toggleOpen)
		check.action = #selector(toggleDone)
		stack.orientation = .vertical
		stack.alignment = .leading
		stack.spacing = 2
		stack.translatesAutoresizingMaskIntoConstraints = false
		for label in [title, details, notes] {
			stack.addArrangedSubview(label)
			label.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
		}
		addSubview(stack)
		for label in [title, notes] { label.perform = { [weak self] in AppModel.shared.open($0, from: self?.row?.task.ref.path ?? "") } }
		indent = triangle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4)
		NSLayoutConstraint.activate([
			indent,
			triangle.widthAnchor.constraint(equalToConstant: 16),
			triangle.centerYAnchor.constraint(equalTo: check.centerYAnchor),
			check.leadingAnchor.constraint(equalTo: triangle.trailingAnchor, constant: 2),
			check.widthAnchor.constraint(equalToConstant: 18),
			check.heightAnchor.constraint(equalToConstant: 18),
			check.topAnchor.constraint(equalTo: topAnchor, constant: 5),
			stack.leadingAnchor.constraint(equalTo: check.trailingAnchor, constant: 6),
			stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
			stack.topAnchor.constraint(equalTo: topAnchor, constant: 5),
			stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
		])
	}
	required init?(coder: NSCoder) { fatalError() }

	func show(_ row: ListRow, today: String) {
		self.row = row
		let task = row.task
		indent.constant = 4 + CGFloat(row.depth) * 22
		triangle.isHidden = !row.canOpen
		triangle.image = Icons.symbol(row.open ? "chevron.down" : "chevron.right", row.open ? "Hide subtasks and notes" : "Show subtasks and notes")
			.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
		triangle.contentTintColor = .secondaryLabelColor

		let closed = row.standing == .completed || row.standing == .cancelled
		let symbol = switch row.standing {
		case .completed: "checkmark.circle.fill"
		case .cancelled: "xmark.circle.fill"
		default: task.status == "IN_PROGRESS" ? "circle.lefthalf.filled" : "circle"
		}
		check.image = Icons.symbol(symbol, closed ? "Done" : "Complete").withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
		let due = DueState(task.effectiveDue, today: today)
		check.contentTintColor = closed ? .secondaryLabelColor
			: due == .overdue ? .systemRed : due == .today ? .dueSoon : .priority(task.priority)

		let text = RowText.parts(task.text, task.parts, font: .systemFont(ofSize: NSFont.systemFontSize), color: closed ? .secondaryLabelColor : .labelColor)
		if closed { text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: text.length)) }
		title.attributedStringValue = text
		let parts = row.details(today: today)
		details.attributedStringValue = RowText.details(parts)
		details.isHidden = parts.isEmpty
		notes.isHidden = !row.open || task.notes.isEmpty
		notes.attributedStringValue = notes.isHidden ? NSAttributedString() : Self.noteText(task.notes)
		stack.alphaValue = row.standing == .left ? 0.55 : row.dimmed ? 0.5 : 1
		check.alphaValue = stack.alphaValue
		setAccessibilityLabel(([task.text] + parts.map { $0.help ?? $0.text }).joined(separator: ", "))
	}

	private static func noteText(_ notes: [NoteLine]) -> NSAttributedString {
		let out = NSMutableAttributedString()
		let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
		for (i, note) in notes.enumerated() {
			let style = NSMutableParagraphStyle()
			style.firstLineHeadIndent = CGFloat(note.depth) * 14
			style.headIndent = style.firstLineHeadIndent + 10
			let line = NSMutableAttributedString(string: (i > 0 ? "\n" : "") + "•  ", attributes: [.font: font, .foregroundColor: NSColor.tertiaryLabelColor])
			let text = RowText.parts(note.text, note.parts, font: font, color: .secondaryLabelColor)
			line.append(text)
			line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
			out.append(line)
		}
		return out
	}

	@objc private func toggleOpen() { if let row { owner?.toggleOpen(row.id) } }
	@objc private func toggleDone() { if let row { owner?.toggleDone(row.id) } }

	/// What is on screen, for comparing with Purist.
	var dump: [String: Any] {
		["title": title.stringValue, "details": row?.details(today: AppModel.shared.store.snapshot?.today ?? "", locale: Locale(identifier: "en_US")).map(\.text) ?? [], "notes": notes.isHidden ? [] : row?.task.notes.map(\.text) ?? []]
	}
}

final class HeaderCell: NSTableCellView {
	static let id = NSUserInterfaceItemIdentifier("header")
	private let label = NSTextField(labelWithString: "")
	override init(frame: NSRect) {
		super.init(frame: frame)
		identifier = Self.id
		label.translatesAutoresizingMaskIntoConstraints = false
		label.lineBreakMode = .byTruncatingTail
		addSubview(label)
		NSLayoutConstraint.activate([
			label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
			label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
			label.topAnchor.constraint(equalTo: topAnchor, constant: 12),
			label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
		])
	}
	required init?(coder: NSCoder) { fatalError() }
	func show(_ text: String, faint: Bool = false) {
		label.stringValue = text
		label.font = faint ? .systemFont(ofSize: NSFont.systemFontSize) : .boldSystemFont(ofSize: NSFont.systemFontSize + 1)
		label.textColor = faint ? .tertiaryLabelColor : .labelColor
	}
}

/// A project due on a day, above that day's tasks.
final class DueProjectCell: NSTableCellView {
	static let id = NSUserInterfaceItemIdentifier("dueProject")
	private let triangle = NSButton(), name = NSButton(), label = NSTextField(labelWithString: "")
	var onToggle: (() -> Void)?, onOpen: (() -> Void)?
	override init(frame: NSRect) {
		super.init(frame: frame)
		identifier = Self.id
		for b in [triangle, name] {
			b.isBordered = false
			b.target = self
			b.refusesFirstResponder = true
			b.setButtonType(.momentaryChange)
		}
		triangle.imagePosition = .imageOnly
		triangle.action = #selector(toggle)
		name.action = #selector(open)
		name.imagePosition = .imageLeading
		label.textColor = .secondaryLabelColor
		label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
		let stack = NSStackView(views: [triangle, name, label])
		stack.spacing = 6
		stack.translatesAutoresizingMaskIntoConstraints = false
		triangle.widthAnchor.constraint(equalToConstant: 16).isActive = true
		addSubview(stack)
		NSLayoutConstraint.activate([
			stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4), stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
			stack.topAnchor.constraint(equalTo: topAnchor, constant: 5), stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
		])
	}
	required init?(coder: NSCoder) { fatalError() }
	func show(_ due: DueProject) {
		let count = due.project.openTasks ?? 0
		triangle.image = Icons.symbol(due.open ? "chevron.down" : "chevron.right", due.open ? "Hide its tasks" : "Show its tasks").withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
		triangle.isEnabled = count > 0
		name.image = Icons.symbol("folder")
		name.attributedTitle = NSAttributedString(string: " " + due.project.name, attributes: [
			.font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize), .foregroundColor: due.late ? NSColor.systemRed : .labelColor,
		])
		label.stringValue = "Project due" + (count > 0 ? " · \(count) \(count == 1 ? "task" : "tasks")" : "")
	}
	@objc private func toggle() { onToggle?() }
	@objc private func open() { onOpen?() }
}
