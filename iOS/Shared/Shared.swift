import Foundation
import PuristCore
import Security

/// What the app and its share extension both use: the server, the token and the folder for shared tasks.
enum Shared {
	private static func plist(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
	/// Nil when this copy was signed without the App Group. Then sharing does not work, and Settings says so.
	static let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: plist("PuristAppGroup"))
	static let defaults = folder == nil ? UserDefaults.standard : UserDefaults(suiteName: plist("PuristAppGroup")) ?? .standard
	static var box: ShareBox? { folder.map { ShareBox(folder: $0.appendingPathComponent("shared-tasks")) } }
	static let words = Words(device: "this device", peer: "Purist")

	#if DEV
	static let isDev = true
	static let onlyVaults: Set<String>? = ["test-vault"]
	#else
	static let isDev = false
	static let onlyVaults: Set<String>? = nil
	#endif

	// MARK: The server

	static var access: ServerAccess? {
		guard let text = defaults.string(forKey: "server"), case .success(let url) = ServerAccess.address(text, insecure: isDev), let token = Token.load() else { return nil }
		return ServerAccess(address: url, token: token)
	}
	static func save(_ access: ServerAccess) throws {
		try Token.save(access.token)
		defaults.set(access.address.absoluteString, forKey: "server")
	}
	static func client() -> HTTPClient { HTTPClient(access: access, words: words, onlyVaults: onlyVaults) }

	enum Token {
		struct Failure: LocalizedError { var status: OSStatus; var errorDescription: String? { "The token could not be kept in the Keychain (\(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"))." } }
		private static func query(shared: Bool) -> [CFString: Any] {
			var q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "purist-server", kSecAttrAccount: "token", kSecUseDataProtectionKeychain: true]
			if shared { q[kSecAttrAccessGroup] = plist("PuristKeychainGroup") }
			return q
		}
		static func load() -> String? {
			for shared in [true, false] {
				var q = query(shared: shared), out: CFTypeRef?
				q[kSecReturnData] = true
				if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data { return String(data: data, encoding: .utf8) }
			}
			return nil
		}
		static func save(_ token: String) throws {
			var status = errSecSuccess
			// Without the shared group the app still works by itself.
			for shared in [true, false] {
				let q = query(shared: shared)
				SecItemDelete(q as CFDictionary)
				var new = q
				new[kSecValueData] = Data(token.utf8)
				// Readable after the first unlock, so a send can finish with the phone locked. Never leaves this device.
				new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
				status = SecItemAdd(new as CFDictionary, nil)
				if status == errSecSuccess { return }
			}
			throw Failure(status: status)
		}
	}
}
