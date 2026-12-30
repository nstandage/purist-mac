import AppKit

/// The name of what is shown, above the list. A project's name can be selected, like a row above the first task.
final class TitleBar: NSView {
	private let name = NSTextField(labelWithString: ""), back = NSBox()
	/// Set for a project. Without it the name is only text.
	private var select: (() -> Void)?
	/// A click where there is no project's name to select.
	var onEmptyClick: (() -> Void)?
	var makeMenu: (() -> NSMenu?)?
	private(set) var isSelected = false

	init() {
		super.init(frame: .zero)
		back.boxType = .custom
		back.titlePosition = .noTitle
		back.borderWidth = 0
		back.cornerRadius = 6
		name.font = .systemFont(ofSize: 20, weight: .bold)
		name.lineBreakMode = .byTruncatingTail
		name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		for v in [back, name] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
		NSLayoutConstraint.activate([
			back.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), back.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
			back.topAnchor.constraint(equalTo: topAnchor, constant: 6), back.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
			name.leadingAnchor.constraint(equalTo: back.leadingAnchor, constant: 8), name.trailingAnchor.constraint(lessThanOrEqualTo: back.trailingAnchor, constant: -8),
			name.topAnchor.constraint(equalTo: back.topAnchor, constant: 3), name.bottomAnchor.constraint(equalTo: back.bottomAnchor, constant: -3),
		])
	}
	required init?(coder: NSCoder) { fatalError() }

	func show(_ title: String, select: (() -> Void)? = nil) {
		self.select = select
		name.stringValue = title
		setAccessibilityElement(true)
		setAccessibilityRole(select == nil ? .staticText : .button)
		setAccessibilityLabel(title)
	}
	/// - Parameter active: the list has the keyboard, so it looks as a selected task does.
	func mark(selected: Bool, active: Bool) {
		isSelected = selected
		back.fillColor = !selected ? .clear : active ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor
		name.textColor = selected && active ? .alternateSelectedControlTextColor : .labelColor
		setAccessibilitySelected(selected)
	}
	var text: String { name.stringValue }

	/// The name itself is not to take clicks.
	override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
	override func mouseDown(with event: NSEvent) { if let select { select() } else { onEmptyClick?() } }
	override func accessibilityPerformPress() -> Bool { select?(); return select != nil }
	override func menu(for event: NSEvent) -> NSMenu? {
		guard let select else { return nil }
		select()
		return makeMenu?()
	}
}
