#if os(macOS)
import Foundation

/// Which Obsidian and vault the app talks to, and with what `HOME`. The CLI's socket lives in `HOME`,
/// so `HOME` decides which Obsidian answers.
public struct Instance: Hashable, Sendable {
	public enum Kind: Hashable, Sendable {
		/// Development: a separate Obsidian with its own profile, on a vault that is not real.
		case test(profile: String)
		case real
	}
	public let kind: Kind
	public let home: String
	/// The vault's real path, symlinks resolved.
	public let vault: String

	public var vaultName: String { (vault as NSString).lastPathComponent }
	public static let obsidianFolder = "/Applications/Obsidian.app/Contents/MacOS"
	public var cli: String { "\(Self.obsidianFolder)/obsidian-cli" }

	/// A minimal environment. `HOME` is always set, so it can never fall back to another one.
	public var environment: [String: String] {
		["HOME": home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8"]
	}
}

public struct InstanceError: LocalizedError, Hashable, Sendable {
	public let message: String
	public init(_ message: String) { self.message = message }
	public var errorDescription: String? { message }
}

/// The development build's settings, in `dev-instance.json` in its own support folder.
public struct TestInstanceConfig: Codable, Sendable {
	public var home: String
	public var profile: String
	public var vault: String
	public init(home: String, profile: String, vault: String) {
		self.home = home; self.profile = profile; self.vault = vault
	}
}

extension Instance {
	/// The real home folder, from the user database: `HOME` may have been changed.
	public static func realHome() -> String {
		guard let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir else { return NSHomeDirectory() }
		return String(cString: dir)
	}

	static func realPath(_ path: String) -> String? {
		guard let p = realpath(path, nil) else { return nil }
		defer { free(p) }
		return String(cString: p)
	}

	private static func same(_ a: String, _ b: String) -> Bool {
		var x = stat(), y = stat()
		return stat(a, &x) == 0 && stat(b, &y) == 0 && x.st_ino == y.st_ino && x.st_dev == y.st_dev
	}

	/// The same checks as the plugin repo's `scripts/test-env.sh`. Any doubt means no calls at all.
	public static func test(_ config: TestInstanceConfig) throws -> Instance {
		func refuse(_ why: String) -> InstanceError { InstanceError("Not calling Obsidian: \(why)") }
		guard config.home.hasPrefix("/"), let home = realPath(config.home) else { throw refuse("the test HOME does not exist.") }
		let real = realHome()
		guard !same(home, real) else { throw refuse("the test HOME is the real HOME.") }
		guard "\(home)/.obsidian-cli.sock".utf8.count < 104 else { throw refuse("the test HOME path is too long for a socket.") }
		guard let vault = realPath(config.vault), FileManager.default.fileExists(atPath: "\(vault)/.obsidian") else {
			throw refuse("there is no vault at \(config.vault).")
		}
		// The throwaway copy sits next to the plugin's own scripts. Anything else must be marked as generated.
		let isThrowaway = vault.hasSuffix("/test-vault")
			&& FileManager.default.fileExists(atPath: "\((vault as NSString).deletingLastPathComponent)/scripts/test-obsidian.sh")
		guard isThrowaway || FileManager.default.fileExists(atPath: "\(vault)/.purist-synthetic") else {
			throw refuse("\(vault) is not a test vault.")
		}
		guard let profile = realPath(config.profile) else { throw refuse("the test profile does not exist.") }
		let library = realPath("\(real)/Library") ?? "\(real)/Library"
		guard !"\(profile)/".lowercased().hasPrefix("\(library)/".lowercased()) else { throw refuse("\(profile) is not a test profile.") }
		// The profile may know this one vault and no other.
		struct Known: Decodable { struct Vault: Decodable { var path: String }; var vaults: [String: Vault] }
		guard let data = FileManager.default.contents(atPath: "\(profile)/obsidian.json"),
			let known = try? JSONDecoder().decode(Known.self, from: data),
			known.vaults.count == 1, let only = known.vaults.first, realPath(only.value.path) == vault
		else { throw refuse("the test profile does not list just \(vault).") }
		return Instance(kind: .test(profile: profile), home: home, vault: vault)
	}

	/// Stands in when there is no vault to use. Only for a bridge that is blocked.
	public static let nowhere = Instance(kind: .real, home: "/var/empty", vault: "/var/empty")

	public static func real(vault path: String) throws -> Instance {
		guard let vault = realPath(path), FileManager.default.fileExists(atPath: "\(vault)/.obsidian") else {
			throw InstanceError("There is no Obsidian vault at \(path).")
		}
		return Instance(kind: .real, home: realHome(), vault: vault)
	}
}
#endif
