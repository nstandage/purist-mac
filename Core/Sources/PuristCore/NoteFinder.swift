#if os(macOS)
import Foundation

/// Finds the file a link names. A link usually gives only a note's name, but Purist opens notes by their whole path.
public enum NoteFinder {
	/// Every file in the vault, by its path in it. Hidden folders such as `.obsidian` are left out. Only names are read.
	public static func files(in vault: String) -> [String] {
		let all = FileManager.default.enumerator(at: URL(fileURLWithPath: vault, isDirectory: true), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .producesRelativePathURLs])
		return (all?.allObjects as? [URL] ?? []).filter { !$0.hasDirectoryPath }.map(\.relativePath)
	}

	/// - Parameter source: the note the link is in. Of several notes with the name, one beside it comes first, then the one with the shortest path.
	public static func find(_ target: String, from source: String, among files: [String]) -> String? {
		func fold(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }
		func folder(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
		var name = Snapshot.note(target)
		// Only a heading: the note itself.
		if name.isEmpty { return source }
		if name.hasPrefix("./") || name.hasPrefix("../") {
			var at = folder(source).split(separator: "/")
			for part in name.split(separator: "/") where part != "." { if part == ".." { _ = at.popLast() } else { at.append(part) } }
			name = at.joined(separator: "/")
		}
		while name.hasPrefix("/") { name.removeFirst() }
		let folded = files.map { (path: $0, key: fold($0)) }
		for wanted in [fold(name) + ".md", fold(name)] {
			if let exact = folded.first(where: { $0.key == wanted }) { return exact.path }
			let near = folded.filter { $0.key.hasSuffix("/" + wanted) }.map(\.path)
			if let best = near.min(by: { a, b in
				let besideA = folder(a) == folder(source), besideB = folder(b) == folder(source)
				if besideA != besideB { return besideA }
				return a.count == b.count ? a < b : a.count < b.count
			}) { return best }
		}
		return nil
	}
}
#endif
