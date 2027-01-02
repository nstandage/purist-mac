import CryptoKit
import Foundation

/// Where the server is and how to get in.
public struct ServerAccess: Hashable, Sendable {
	public var address: URL
	public var token: String
	public init(address: URL, token: String) { self.address = address; self.token = token }

	public struct Problem: Error, Hashable, Sendable, LocalizedError {
		public var errorDescription: String?
		init(_ text: String) { errorDescription = text }
	}
	/// What was typed, as an address, or what is wrong with it. `insecure` also lets in this computer's own plain addresses, for development.
	public static func address(_ typed: String, insecure: Bool = false) -> Result<URL, Problem> {
		var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
		if text.isEmpty { return .failure(Problem("Type the server’s address, such as https://name.tailnet.ts.net.")) }
		if !text.contains("://") { text = "https://" + text }
		guard let parts = URLComponents(string: text), let host = parts.host, !host.isEmpty else { return .failure(Problem("That is not an address.")) }
		let local = insecure && ["127.0.0.1", "localhost"].contains(host)
		guard parts.scheme?.lowercased() == "https" || (local && parts.scheme?.lowercased() == "http") else { return .failure(Problem("The address must start with https://.")) }
		guard parts.user == nil, parts.password == nil else { return .failure(Problem("The address must not have a name or password in it.")) }
		var clean = URLComponents()
		clean.scheme = parts.scheme?.lowercased(); clean.host = host.lowercased(); clean.port = parts.port
		guard let url = clean.url else { return .failure(Problem("That is not an address.")) }
		return .success(url)
	}
}

/// What the server says about itself and the Obsidian behind it.
public struct ServerStatus: Codable, Hashable, Sendable {
	public struct Server: Codable, Hashable, Sendable { public var version: String }
	public struct Vault: Codable, Hashable, Sendable { public var name: String }
	public struct Health: Codable, Hashable, Sendable { public var state: String; public var detail: String? }
	public var server: Server
	public var vault: Vault
	public var writesEnabled: Bool
	public var health: Health
	/// Missing until Purist has answered the server once.
	public var purist: PuristStatus?

	/// What a write from this app needs.
	static let needed = ["tasks.add", "tasks.complete", "tasks.skip", "projects.update", "favorites.set", "lists.append", "settings.update"]

	/// What stops the lists from being read or changed, besides changes being turned off. Nil when all is well.
	public var problem: String? {
		guard let purist else { return health.detail.flatMap { $0.isEmpty ? nil : $0 } ?? "The server is running, but Obsidian has not answered it yet." }
		guard let methods = purist.purist.methods, Self.needed.allSatisfy(methods.contains) else { return "The Purist plugin on the server’s Mac is too old for this app. Update it there." }
		if !purist.tasks.ok { return purist.tasks.problem ?? "The Tasks plugin is not working on the server’s Mac." }
		if purist.indexing { return "Obsidian is still reading your notes. Try again in a moment." }
		return nil
	}
}

/// Which route carries which of Purist's methods.
enum Routes {
	struct Call: Equatable { var verb: String; var path: String; var body: JSONValue?; var ifMatch: String? }

	private static let writes: [String: (String, String)] = [
		"tasks.add": ("POST", "/v1/tasks"),
		"tasks.complete": ("POST", "/v1/tasks/complete"), "tasks.cancel": ("POST", "/v1/tasks/cancel"), "tasks.skip": ("POST", "/v1/tasks/skip"),
		"tasks.uncomplete": ("POST", "/v1/tasks/uncomplete"), "tasks.uncancel": ("POST", "/v1/tasks/uncancel"),
		"tasks.edit": ("POST", "/v1/tasks/edit"), "tasks.move": ("POST", "/v1/tasks/move"), "tasks.delete": ("POST", "/v1/tasks/delete"),
		"tasks.toProject": ("POST", "/v1/tasks/to-project"),
		"projects.create": ("POST", "/v1/projects"), "projects.update": ("POST", "/v1/projects/update"), "projects.rename": ("POST", "/v1/projects/rename"),
		"lists.append": ("POST", "/v1/lists/append"), "favorites.set": ("PUT", "/v1/favorites"), "settings.update": ("PUT", "/v1/settings"),
	]
	private static func segment(_ s: String) -> String? {
		s.isEmpty ? nil : s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~"))
	}

	static func write(_ method: String, _ params: JSONValue) -> Call? {
		if let (verb, path) = writes[method] { return Call(verb: verb, path: path, body: params) }
		let id = params["id"]?.string.flatMap(segment)
		switch method {
		case "changes.undo": return id.map { Call(verb: "POST", path: "/v1/changes/\($0)/undo") }
		case "perspectives.create": return params["perspective"].map { Call(verb: "POST", path: "/v1/perspectives", body: $0) }
		case "perspectives.update":
			guard let id, let body = params["perspective"], let was = params["ifMatch"]?.string else { return nil }
			return Call(verb: "PUT", path: "/v1/perspectives/\(id)", body: body, ifMatch: was)
		case "perspectives.delete":
			guard let id, let was = params["ifMatch"]?.string else { return nil }
			return Call(verb: "DELETE", path: "/v1/perspectives/\(id)", ifMatch: was)
		default: return nil
		}
	}
	static func read(_ method: String, _ params: JSONValue) -> Call? {
		switch method {
		case "status": Call(verb: "GET", path: "/v1/status")
		case "snapshot": Call(verb: "GET", path: "/v1/snapshot")
		case "changes.list": Call(verb: "GET", path: "/v1/changes")
		case "perspectives.preview": Call(verb: "POST", path: "/v1/perspectives/preview", body: params)
		case "lists.headings": Call(verb: "POST", path: "/v1/lists/headings", body: params)
		default: nil
		}
	}
	/// The same bytes every time, because the server compares them when a key comes back.
	static func bytes(_ body: JSONValue) throws -> Data {
		let e = JSONEncoder()
		e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
		return try e.encode(body)
	}
}

/// Talks to purist-server. It carries out `docs/client-rules.md` there together with `Outbox`.
public final class HTTPClient: NSObject, Transport, @unchecked Sendable {
	public struct Times: Sendable {
		public var read: TimeInterval = 30
		public var write: TimeInterval = 60
		/// Making a project can wait for a template.
		public var slowWrite: TimeInterval = 90
		public init() {}
	}
	public let words: Words
	public let reusesKeys = true
	private let times: Times
	private let configuration: URLSessionConfiguration
	private lazy var session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
	/// The only vaults this build may touch, or nil for any.
	private let onlyVaults: Set<String>?

	private let lock = NSLock()
	private var _access: ServerAccess?
	private var allowed = false
	private var snapshot: (tag: String, answer: Answer)?

	public init(access: ServerAccess?, words: Words, onlyVaults: Set<String>? = nil, times: Times = Times(), configuration: URLSessionConfiguration = .ephemeral) {
		configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
		configuration.urlCache = nil
		configuration.httpCookieStorage = nil
		configuration.waitsForConnectivity = false
		_access = access
		self.words = words
		self.onlyVaults = onlyVaults
		self.times = times
		self.configuration = configuration
	}

	public var access: ServerAccess? {
		get { lock.withLock { _access } }
		set { lock.withLock { guard newValue != _access else { return }; _access = newValue; allowed = false; snapshot = nil } }
	}
	public var source: String { access?.address.absoluteString ?? "" }
	public var sender: String {
		guard let a = access else { return "" }
		return SHA256.hash(data: Data("\(a.address.absoluteString)\n\(a.token)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
	}

	public static let noServer = "There is no server set up yet. Add one in Settings."
	static let tooLate = "The server took too long to answer."
	static let notOurs = "That address answers, but not as a Purist server."

	// MARK: Calls

	public func read(_ method: String, _ params: JSONValue) async -> CallOutcome {
		guard let access else { return .neverRan(Self.noServer) }
		guard let call = Routes.read(method, params) else { return .neverRan("The server has no way to do this.") }
		if let why = await refusal(access) { return .neverRan(why) }
		switch await send(call, access, key: nil, timeout: times.read) {
		case .unknown(let why), .pending(let why): return .neverRan(why)
		case let other: return other
		}
	}

	public func write(_ id: RequestID, _ method: String, _ params: JSONValue, readOnly: Bool) async -> CallOutcome {
		guard let access else { return .neverRan(Self.noServer) }
		if readOnly { return .rejected(PuristError(code: "read_only", message: "Changes are turned off.")) }
		guard let call = Routes.write(method, params) else { return .rejected(PuristError(code: "bad_request", message: "The server has no way to do this.")) }
		if let why = await refusal(access) { return .neverRan(why) }
		return await send(call, access, key: id, timeout: method == "projects.create" || method == "tasks.toProject" ? times.slowWrite : times.write)
	}

	/// What a server says about itself, for an address and token that may not be in use yet.
	public func status(of access: ServerAccess) async -> Result<ServerStatus, PuristError> {
		switch await send(Call(verb: "GET", path: "/v1/status"), access, key: nil, timeout: 15) {
		case .finished(let answer):
			guard let s = try? answer.decode(ServerStatus.self) else { return .failure(PuristError(code: "not_ours", message: Self.notOurs)) }
			if let why = vaultProblem(s) { return .failure(PuristError(code: "wrong_vault", message: why)) }
			return .success(s)
		case .rejected(let e): return .failure(e)
		case .neverRan(let why), .unknown(let why), .pending(let why): return .failure(PuristError(code: "unreachable", message: why, retryable: true))
		}
	}
	private typealias Call = Routes.Call

	/// Development builds ask the server which vault it has before anything else, and go no further on a real one.
	private func refusal(_ access: ServerAccess) async -> String? {
		guard onlyVaults != nil, !lock.withLock({ allowed }) else { return nil }
		switch await status(of: access) {
		case .success: lock.withLock { if _access == access { allowed = true } }; return nil
		case .failure(let e): return e.message
		}
	}
	private func vaultProblem(_ s: ServerStatus) -> String? {
		guard let onlyVaults, !onlyVaults.contains(s.vault.name) else { return nil }
		return "This is the development app, which only works with a test vault."
	}

	private func send(_ call: Call, _ access: ServerAccess, key: RequestID?, timeout: TimeInterval) async -> CallOutcome {
		guard let url = URL(string: access.address.absoluteString + call.path) else { return .neverRan("That is not an address.") }
		var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
		r.httpMethod = call.verb
		r.setValue("Bearer \(access.token)", forHTTPHeaderField: "Authorization")
		if let key { r.setValue(key.uuid, forHTTPHeaderField: "Idempotency-Key") }
		if let was = call.ifMatch { r.setValue("\"\(was)\"", forHTTPHeaderField: "If-Match") }
		if let body = call.body {
			guard let bytes = try? Routes.bytes(body) else { return .neverRan("The request could not be written.") }
			r.httpBody = bytes
			r.setValue("application/json", forHTTPHeaderField: "Content-Type")
		}
		let isSnapshot = call.path == "/v1/snapshot"
		// Only while holding what "not changed" would refer to.
		let held = isSnapshot ? lock.withLock { snapshot } : nil
		if let held { r.setValue(held.tag, forHTTPHeaderField: "If-None-Match") }
		do {
			let (data, response) = try await session.data(for: r)
			guard let http = response as? HTTPURLResponse else { return .pending(Self.notOurs) }
			if http.statusCode == 304, let held { return .finished(held.answer) }
			let outcome = Self.outcome(status: http.statusCode, data: data)
			if isSnapshot, case .finished(let answer) = outcome, let tag = http.value(forHTTPHeaderField: "ETag") {
				lock.withLock { if _access == access { snapshot = (tag, answer) } }
			}
			return outcome
		} catch { return Self.outcome(of: error, peer: words.peer) }
	}

	private final class NoRedirects: NSObject, URLSessionTaskDelegate {
		/// The token goes to the address that was typed and nowhere else.
		func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
	}

	// MARK: What an answer means

	/// For a change. A read is always safe to make again, whatever this says.
	static func outcome(status: Int, data: Data) -> CallOutcome {
		struct Failure: Decodable { var error: PuristError }
		if (200..<300).contains(status) {
			guard let body = Answer(body: data) else { return .pending(notOurs) }
			return .finished(body)
		}
		if let error = (try? JSONDecoder().decode(Failure.self, from: data))?.error {
			switch error.code {
			case "in_progress": return .pending(error.message)
			case "obsidian_unavailable": return .neverRan(error.message)
			case "outcome_unknown", "internal": return .unknown(error.message)
			default: return .rejected(error)
			}
		}
		// Something in between answered. Only a failure on the far side leaves it open whether the server got the request.
		if status >= 500 { return .pending("Tailscale answered, but the Purist server behind it did not. Is it running?") }
		return .neverRan(notOurs)
	}

	static func outcome(of error: Error, peer: String) -> CallOutcome {
		guard let e = error as? URLError else { return .pending(error.localizedDescription) }
		switch e.code {
		// Nothing was sent: there was no connection to send it on.
		case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive: return .neverRan("This device is offline.")
		case .cannotFindHost, .dnsLookupFailed: return .neverRan("The server was not found. Is Tailscale on, and is the address right?")
		case .cannotConnectToHost: return .neverRan("The server refused the connection. Is it running, and is Tailscale on?")
		case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected, .clientCertificateRequired:
			return .neverRan("A secure connection to the server could not be made.")
		case .appTransportSecurityRequiresSecureConnection, .badURL, .unsupportedURL: return .neverRan("The address must start with https://.")
		case .timedOut: return .pending(tooLate + " Is Tailscale on?")
		case .networkConnectionLost: return .pending("The connection was lost before the server answered.")
		default: return .pending(e.localizedDescription)
		}
	}
}
