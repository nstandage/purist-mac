import AppKit
import PuristCore

/// What differs between "Purist Dev" and "Purist".
@MainActor
enum AppConfig {
	#if DEV
	static let isDev = true
	#else
	static let isDev = false
	#endif

	static let bundleID = Bundle.main.bundleIdentifier ?? (isDev ? "com.nathanstandage.purist.dev" : "com.nathanstandage.purist")

	/// Settings, the queue, the cache and the spool. Each build has its own.
	static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(bundleID)

	/// Which Obsidian to talk to, or why none.
	static func instance(vault: String?) -> Result<Instance, InstanceError> {
		Result {
			if isDev {
				guard let data = try? Data(contentsOf: folder.appendingPathComponent("dev-instance.json")),
					let config = try? JSONDecoder().decode(TestInstanceConfig.self, from: data)
				else { throw InstanceError("The test Obsidian is not set up. Run scripts/configure-dev.sh.") }
				return try Instance.test(config)
			}
			guard let vault else { throw InstanceError("Choose your vault in Settings.") }
			return try Instance.real(vault: vault)
		}.mapError { $0 as? InstanceError ?? InstanceError($0.localizedDescription) }
	}
}
