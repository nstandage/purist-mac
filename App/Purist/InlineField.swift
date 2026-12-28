import AppKit

/// A field in a list row, for a title being typed. Leaving it saves; Esc gives up.
final class InlineField: NSTextField, NSTextFieldDelegate {
	var onCommit: ((String) -> Void)?, onCancel: (() -> Void)?, onTyped: ((String) -> Void)?
	private var isDone = false

	convenience init(_ text: String) {
		self.init(string: text)
		delegate = self
		isBordered = false
		drawsBackground = false
		focusRingType = .none
		font = .systemFont(ofSize: NSFont.systemFontSize)
		cell?.usesSingleLineMode = true
		cell?.isScrollable = true
		translatesAutoresizingMaskIntoConstraints = false
		setContentHuggingPriority(.defaultLow, for: .horizontal)
	}
	private func finish(_ work: () -> Void) {
		guard !isDone else { return }
		isDone = true
		work()
	}
	func control(_ control: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
		switch s {
		case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), #selector(NSResponder.insertTab(_:)):
			finish { onCommit?(stringValue) }
			return true
		case #selector(NSResponder.cancelOperation(_:)):
			finish { onCancel?() }
			return true
		default: return false
		}
	}
	func controlTextDidChange(_ obj: Notification) { onTyped?(stringValue) }
	func controlTextDidEndEditing(_ obj: Notification) { finish { onCommit?(stringValue) } }
}

/// The row of a task that is being typed.
final class DraftCell: NSTableCellView {
	static let id = NSUserInterfaceItemIdentifier("draft")
	let field = InlineField("")
	private var indent: NSLayoutConstraint!
	override init(frame: NSRect) {
		super.init(frame: frame)
		identifier = Self.id
		let circle = NSImageView(image: Icons.symbol("circle").withSymbolConfiguration(.init(pointSize: 15, weight: .regular))!)
		circle.contentTintColor = .tertiaryLabelColor
		circle.translatesAutoresizingMaskIntoConstraints = false
		field.placeholderString = "New task"
		field.setAccessibilityLabel("New task")
		addSubview(circle)
		addSubview(field)
		indent = circle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22)
		NSLayoutConstraint.activate([
			indent, circle.widthAnchor.constraint(equalToConstant: 18), circle.topAnchor.constraint(equalTo: topAnchor, constant: 5), circle.heightAnchor.constraint(equalToConstant: 18),
			field.leadingAnchor.constraint(equalTo: circle.trailingAnchor, constant: 4), field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
			field.topAnchor.constraint(equalTo: topAnchor, constant: 5), field.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
		])
	}
	required init?(coder: NSCoder) { fatalError() }
	func show(depth: Int) { indent.constant = 22 + CGFloat(depth) * 22 }
}
