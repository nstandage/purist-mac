import AppKit
import PuristCore

enum Icons {
	static func symbol(lucide: String) -> NSImage? {
		NSImage(systemSymbolName: Symbols.name(lucide: lucide), accessibilityDescription: nil) ?? NSImage(systemSymbolName: Symbols.fallback, accessibilityDescription: nil)
	}
	static func symbol(_ name: String, _ label: String? = nil) -> NSImage { NSImage(systemSymbolName: name, accessibilityDescription: label) ?? NSImage() }
}

extension NSColor {
	/// Yellow that can be read as text in light mode too.
	static let dueSoon = NSColor(name: "dueSoon") { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .systemYellow : NSColor(red: 0.62, green: 0.45, blue: 0, alpha: 1) }

	static func priority(_ p: Priority) -> NSColor {
		switch p {
		case .highest: .systemRed
		case .high: .systemOrange
		case .medium: .dueSoon
		case .none: .secondaryLabelColor
		case .low: .systemBlue
		case .lowest: .systemGray
		}
	}
	static func tone(_ t: Detail.Tone) -> NSColor {
		switch t {
		case .plain: .secondaryLabelColor
		case .overdue: .systemRed
		case .today: .dueSoon
		case .warning: .systemOrange
		}
	}
}
