import AppKit
import PuristCore

/// One day in the calendar.
private final class CalendarDay: NSButton {
	var day = "", isOutside = false, isToday = false, isChosen = false, isAt = false
	override func draw(_ dirtyRect: NSRect) {
		let side = min(bounds.width, bounds.height) - 2
		let circle = NSBezierPath(ovalIn: NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side).insetBy(dx: 0.5, dy: 0.5))
		if isChosen { NSColor.controlAccentColor.setFill(); circle.fill() } else if isAt || isHighlighted { NSColor.quaternaryLabelColor.setFill(); circle.fill() }
		if isToday, !isChosen { NSColor.controlAccentColor.setStroke(); circle.stroke() }
		let color: NSColor = isChosen ? .alternateSelectedControlTextColor : isOutside ? .tertiaryLabelColor : isToday ? .controlAccentColor : .labelColor
		let text = NSAttributedString(string: title, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: isToday || isChosen ? .semibold : .regular), .foregroundColor: color])
		let size = text.size()
		text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
	}
}

/// A month to pick a day from. Arrow keys move around it and Return picks.
@MainActor
final class CalendarView: NSView {
	private let chosen: String?, today: String
	private let onPick: (String) -> Void
	/// The day the arrow keys are on. Its month is the one shown.
	private var at: String
	private var usesKeys = false
	private let month = NSTextField(labelWithString: "")
	private var cells: [CalendarDay] = []
	private static let side: CGFloat = 28

	init(chosen: String?, today: String, onPick: @escaping (String) -> Void) {
		self.chosen = chosen
		self.today = today
		self.onPick = onPick
		at = chosen ?? today
		super.init(frame: .zero)
		month.font = .systemFont(ofSize: 13, weight: .semibold)
		month.setContentHuggingPriority(.init(1), for: .horizontal)
		func arrow(_ symbol: String, _ label: String, _ action: Selector) -> NSButton {
			let b = NSButton(image: Icons.symbol(symbol, label), target: self, action: action)
			b.isBordered = false
			b.toolTip = label
			b.refusesFirstResponder = true
			b.widthAnchor.constraint(equalToConstant: 22).isActive = true
			return b
		}
		let header = NSStackView(views: [month, arrow("chevron.left", "Previous month", #selector(previous)), arrow("circle.fill", "This month", #selector(current)), arrow("chevron.right", "Next month", #selector(next))])
		(header.arrangedSubviews[2] as? NSButton)?.image = Icons.symbol("circle.fill", "This month").withSymbolConfiguration(.init(pointSize: 6, weight: .regular))
		header.spacing = 2
		let calendar = Calendar.current
		let names = calendar.veryShortStandaloneWeekdaySymbols
		let titles = (0..<7).map { i in
			let l = NSTextField(labelWithString: names[(calendar.firstWeekday - 1 + i) % 7])
			l.font = .systemFont(ofSize: 10, weight: .medium)
			l.textColor = .secondaryLabelColor
			l.alignment = .center
			l.setAccessibilityElement(false)
			return l
		}
		cells = (0..<42).map { _ in
			let c = CalendarDay(title: "", target: self, action: #selector(pressed))
			c.isBordered = false
			c.refusesFirstResponder = true
			c.widthAnchor.constraint(equalToConstant: Self.side).isActive = true
			c.heightAnchor.constraint(equalToConstant: Self.side).isActive = true
			return c
		}
		let grid = NSGridView(views: [titles] + stride(from: 0, to: 42, by: 7).map { Array(cells[$0..<$0 + 7]) })
		grid.rowSpacing = 0
		grid.columnSpacing = 0
		for i in 0..<7 { grid.column(at: i).width = Self.side; grid.column(at: i).xPlacement = .fill }
		let all = NSStackView(views: [header, grid])
		all.orientation = .vertical
		all.spacing = 8
		all.translatesAutoresizingMaskIntoConstraints = false
		addSubview(all)
		NSLayoutConstraint.activate([
			all.topAnchor.constraint(equalTo: topAnchor, constant: 12), all.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
			all.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), all.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
			header.widthAnchor.constraint(equalTo: grid.widthAnchor, constant: -8),
		])
		fill()
	}
	required init?(coder: NSCoder) { fatalError() }

	private func fill() {
		month.stringValue = Day.monthTitle(at)
		for (c, day) in zip(cells, Day.monthGrid(at, firstWeekday: Calendar.current.firstWeekday)) {
			c.day = day
			c.title = String(Int(day.suffix(2))!)
			c.isOutside = day.prefix(7) != at.prefix(7)
			c.isToday = day == today
			c.isChosen = day == chosen
			c.isAt = usesKeys && day == at
			c.setAccessibilityLabel(Day.short(day, today: today, weekday: true) + (day == today ? ", today" : "") + (day == chosen ? ", selected" : ""))
			c.needsDisplay = true
		}
	}
	private func go(_ day: String) { at = day; fill() }
	@objc private func previous() { go(Day.addingMonths(-1, to: at)) }
	@objc private func next() { go(Day.addingMonths(1, to: at)) }
	@objc private func current() { go(today) }
	@objc private func pressed(_ sender: NSButton) { onPick((sender as! CalendarDay).day) }

	override var acceptsFirstResponder: Bool { true }
	override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }
	private func step(_ days: Int) { usesKeys = true; go(Day.adding(days, to: at)) }
	override func moveLeft(_ sender: Any?) { step(-1) }
	override func moveRight(_ sender: Any?) { step(1) }
	override func moveUp(_ sender: Any?) { step(-7) }
	override func moveDown(_ sender: Any?) { step(7) }
	override func scrollPageUp(_ sender: Any?) { previous() }
	override func scrollPageDown(_ sender: Any?) { next() }
	override func insertNewline(_ sender: Any?) { onPick(at) }
	override func cancelOperation(_ sender: Any?) { window?.performClose(nil) }

	#if DEV
	/// Clicks a day as the mouse would, going to its month first.
	func click(_ day: String) {
		while at.prefix(7) < day.prefix(7) { next() }
		while at.prefix(7) > day.prefix(7) { previous() }
		cells.first { $0.day == day }?.performClick(nil)
	}
	#endif
}
