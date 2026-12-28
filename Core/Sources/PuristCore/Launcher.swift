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
			let config = NSWorkspace.OpenConfiguration()
			config.activates = false
			config.addsToRecentItems = false
			NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/Applications/Obsidian.app"), configuration: config)
			return nil
		}
	}

	/// A program started directly comes to the front by itself. This puts back what was there, once.
	@MainActor
	private static func giveBackFocus(to front: NSRunningApplication?, from pid: pid_t) {
		guard let front else { return }
		Task { @MainActor in
			for _ in 0..<100 {
				try? await Task.sleep(nanoseconds: 100_000_000)
				if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { front.activate(); return }
			}
		}
	}
}
