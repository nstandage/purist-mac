#if os(macOS)
import AppKit

/// Starts Obsidian when something is waiting to be sent.
public enum Launcher {
	/// Starts it without bringing it to the front. Returns why it can't, or nil.
	@MainActor
	public static func start(_ instance: Instance) -> String? {
		switch instance.kind {
		case .test(let profile):
			// The plugin's own script makes every check again and refuses if one is already running.
			// Never by bundle ID or link: macOS could open the real Obsidian.
			let script = ((instance.vault as NSString).deletingLastPathComponent as NSString).appendingPathComponent("scripts/test-obsidian.sh")
			guard instance.vault.hasSuffix("/test-vault"), FileManager.default.fileExists(atPath: script) else { return "Start the test Obsidian yourself." }
			let front = NSWorkspace.shared.frontmostApplication
			let process = Process()
			process.executableURL = URL(fileURLWithPath: "/bin/sh")
			process.arguments = [script]
			process.environment = instance.environment.merging(
				["PURIST_TEST_HOME": instance.home, "PURIST_TEST_VAULT": instance.vault, "PURIST_TEST_PROFILE": profile], uniquingKeysWith: { $1 })
			process.standardInput = FileHandle.nullDevice
			process.standardOutput = FileHandle.nullDevice
			process.standardError = FileHandle.nullDevice
			do { try process.run() } catch { return "The test Obsidian could not be started: \(error.localizedDescription)" }
			giveBackFocus(to: front, from: process.processIdentifier)
			return nil
		case .real:
			let front = NSWorkspace.shared.frontmostApplication
			let config = NSWorkspace.OpenConfiguration()
			config.activates = false
			config.addsToRecentItems = false
			NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/Applications/Obsidian.app"), configuration: config) { app, _ in
				guard let pid = app?.processIdentifier else { return }
				Task { @MainActor in giveBackFocus(to: front, from: pid) }
			}
			return nil
		}
	}

	/// What may be opened to put an app back in front. Never Obsidian: macOS takes the test one and the real one for the same
	/// app, so opening it from the dev build could reach the real one.
	static func reopenable(_ id: String?, _ url: URL?) -> URL? {
		guard let id, let url, id.lowercased() != "md.obsidian", url.lastPathComponent.lowercased() != "obsidian.app" else { return nil }
		return url
	}

	/// A program started directly comes to the front by itself, and again when its window appears. This puts back what was
	/// there, only in the first seconds, so that going to Obsidian on purpose afterwards works.
	@MainActor
	private static func giveBackFocus(to front: NSRunningApplication?, from pid: pid_t) {
		guard let front, front.processIdentifier != pid else { return }
		func taken() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
		Task { @MainActor in
			let end = Date().addingTimeInterval(5)
			while Date() < end {
				try? await Task.sleep(nanoseconds: 50_000_000)
				guard taken() else { continue }
				front.activate()
				try? await Task.sleep(nanoseconds: 100_000_000)
				// macOS ignores that from an app that isn't in front itself, but not a request to open the app.
				guard taken() else { continue }
				guard !front.isTerminated, let url = reopenable(front.bundleIdentifier, front.bundleURL) else { return }
				let config = NSWorkspace.OpenConfiguration()
				config.addsToRecentItems = false
				_ = try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
			}
		}
	}
}
#endif
