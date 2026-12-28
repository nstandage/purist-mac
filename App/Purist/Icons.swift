import AppKit
import PuristCore

/// Purist names icons after the Lucide set. These are the closest system symbols.
enum Icons {
	private static let map = [
		"inbox": "tray", "calendar-days": "calendar", "calendar": "calendar", "calendar-clock": "calendar.badge.clock", "calendar-check": "calendar.badge.checkmark",
		"layers": "square.3.layers.3d", "star": "star", "flag": "flag", "clock": "clock", "timer": "timer", "hourglass": "hourglass", "alarm-clock": "alarm", "tag": "tag",
		"folder": "folder", "house": "house", "home": "house", "shopping-bag": "bag", "shopping-cart": "cart", "briefcase": "briefcase", "phone": "phone", "mail": "envelope",
		"user": "person", "users": "person.2", "heart": "heart", "zap": "bolt", "sun": "sun.max", "moon": "moon", "coffee": "cup.and.saucer", "book": "book", "book-open": "book",
		"music": "music.note", "video": "video", "camera": "camera", "car": "car", "plane": "airplane", "map-pin": "mappin", "check": "checkmark", "check-circle": "checkmark.circle",
		"circle": "circle", "list": "list.bullet", "list-todo": "checklist", "target": "target", "lightbulb": "lightbulb", "laptop": "laptopcomputer", "monitor": "display",
		"dumbbell": "dumbbell", "wrench": "wrench", "hammer": "hammer", "dollar-sign": "dollarsign", "gift": "gift", "bell": "bell", "bookmark": "bookmark", "eye": "eye",
		"pause": "pause", "play": "play", "rocket": "paperplane", "search": "magnifyingglass", "archive": "archivebox", "file-text": "doc.text", "message-circle": "message",
		"globe": "globe", "leaf": "leaf", "smile": "face.smiling", "brain": "brain", "graduation-cap": "graduationcap", "pencil": "pencil", "palette": "paintpalette",
	]
	static func symbol(lucide: String) -> NSImage? {
		let name = map[lucide] ?? map[lucide.replacingOccurrences(of: "lucide-", with: "")]
		return NSImage(systemSymbolName: name ?? lucide.replacingOccurrences(of: "-", with: "."), accessibilityDescription: nil)
			?? NSImage(systemSymbolName: "square.3.layers.3d", accessibilityDescription: nil)
	}
	static func symbol(_ name: String, _ label: String? = nil) -> NSImage { NSImage(systemSymbolName: name, accessibilityDescription: label) ?? NSImage() }

	static func symbol(_ icon: Detail.Icon) -> String {
		switch icon {
		case .due: "calendar"
		case .inheritedDue: "calendar.badge.clock"
		case .conflict: "exclamationmark.triangle.fill"
		case .start: "airplane.departure"
		case .scheduled: "hourglass"
		case .recurrence: "repeat"
		case .blocked: "lock.fill"
		case .flag: "flag.fill"
		case .crumb: "arrow.turn.left.up"
		}
	}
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
