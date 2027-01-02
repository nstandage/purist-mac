#if os(macOS)
import Foundation

/// The request files, in a private folder outside the vault.
public struct Spool: Sendable {
	public let folder: URL

	public init(folder: URL) throws {
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
		try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
		self.folder = URL(fileURLWithPath: Instance.realPath(folder.path) ?? folder.path)
	}

	enum Kind: String, CaseIterable { case request, started, response }
	func url(_ id: RequestID, _ kind: Kind) -> URL { folder.appendingPathComponent("\(id).\(kind.rawValue).json") }
	func exists(_ id: RequestID, _ kind: Kind) -> Bool { access(url(id, kind).path, F_OK) == 0 }
	func read<T: Decodable>(_ type: T.Type, _ id: RequestID, _ kind: Kind) -> T? {
		(try? Data(contentsOf: url(id, kind))).flatMap { try? JSONDecoder().decode(type, from: $0) }
	}

	func write(_ request: BridgeRequest, _ id: RequestID) throws {
		let target = url(id, .request), temp = target.appendingPathExtension("tmp")
		let data = try JSONEncoder().encode(request)
		guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
			throw CocoaError(.fileWriteUnknown)
		}
		guard rename(temp.path, target.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
	}

	public func remove(_ id: RequestID) {
		for kind in Kind.allCases {
			unlink(url(id, kind).path)
			unlink(url(id, kind).appendingPathExtension("tmp").path)
		}
	}

	/// Deletes files left by earlier runs, except those of requests still to be settled.
	public func clean(keeping ids: Set<RequestID>) {
		for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
			guard let id = RequestID(String(name.prefix(32))), !ids.contains(id) else { continue }
			unlink(folder.appendingPathComponent(name).path)
		}
	}

	var base64url: String {
		Data(folder.path.utf8).base64EncodedString()
			.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
	}
}

/// Rings Purist's doorbell. A protocol so tests can stand in for Obsidian.
public protocol Doorbell: Sendable {
	/// Starts the call and returns at once. `done` gets the CLI's exit code and what it printed, which only
	/// ever words a reason: neither says whether the request ran.
	func ring(vaultName: String, code: String, done: @escaping @Sendable (Int32, String) -> Void) -> @Sendable () -> Void
}

public struct ObsidianCLI: Doorbell {
	let instance: Instance
	public init(instance: Instance) { self.instance = instance }

	public func ring(vaultName: String, code: String, done: @escaping @Sendable (Int32, String) -> Void) -> @Sendable () -> Void {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: instance.cli)
		process.arguments = ["vault=\(vaultName)", "eval", "code=\(code)"]
		process.environment = instance.environment
		process.standardInput = FileHandle.nullDevice
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		do { try process.run() } catch {
			done(-1, "Obsidian is not installed in Applications, or its command line tool is missing.")
			return {}
		}
		DispatchQueue.global(qos: .userInitiated).async {
			// Reading to the end keeps a full pipe from blocking the CLI.
			let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
			process.waitUntilExit()
			done(process.terminationStatus, text)
		}
		return { if process.isRunning { process.terminate() } }
	}
}

/// Sends requests to Purist, one at a time.
public final class Bridge: @unchecked Sendable {
	public struct Times: Sendable {
		var poll: TimeInterval = 0.01
		var startWithin = BridgeRules.startWithin
		var grace = BridgeRules.grace
		var answerWithin: @Sendable (String) -> TimeInterval = { BridgeRules.answerWithin($0) }
		public init() {}
	}

	public let instance: Instance
	public let spool: Spool
	private let doorbell: Doorbell
	private let device: String
	private let times: Times
	private let lock = NSLock()
	private var last: Task<Void, Never>?
	/// Why no call may be made at all, or nil.
	public let blocked: String?

	public init(instance: Instance, spool: Spool, doorbell: Doorbell? = nil, device: String, times: Times = Times(), blocked: String? = nil) {
		self.blocked = blocked
		self.instance = instance
		self.spool = spool
		self.doorbell = doorbell ?? ObsidianCLI(instance: instance)
		self.device = device
		self.times = times
	}

	/// Runs `work` after everything asked for before it has finished.
	private func inTurn<T: Sendable>(_ work: @escaping @Sendable () async -> T) async -> T {
		let task: Task<T, Never> = lock.withLock {
			let before = last
			let task = Task { await before?.value; return await work() }
			last = Task { _ = await task.value }
			return task
		}
		return await task.value
	}

	/// A call that only reads. Never `unknown`: it can always be made again.
	public func read(_ method: String, _ params: JSONValue = [:]) async -> CallOutcome {
		let id = RequestID()
		return await inTurn {
			let outcome = await self.exchange(id, method, params, isWrite: false, readOnly: true)
			self.spool.remove(id)
			if case .unknown(let why) = outcome { return .neverRan(why) }
			return outcome
		}
	}

	/// A change. The caller has saved `id` first, and removes the spool files once the outcome is saved.
	public func write(_ id: RequestID, _ method: String, _ params: JSONValue, readOnly: Bool) async -> CallOutcome {
		await inTurn { await self.exchange(id, method, params, isWrite: true, readOnly: readOnly) }
	}

	/// What became of a change that was being sent when the app last quit.
	public func settle(_ id: RequestID, sentAt: Date) async -> CallOutcome {
		await inTurn { await self.settleNow(id, sentAt: sentAt) }
	}

	public func hasAnswer(_ id: RequestID) -> Bool { spool.exists(id, .response) }

	private func settleNow(_ id: RequestID, sentAt: Date) async -> CallOutcome {
		let startBy = sentAt.addingTimeInterval(times.startWithin)
		while true {
			if let done = readResponse(id, isWrite: true) { return done }
			if let started = spool.read(BridgeStarted.self, id, .started) {
				return await askState(id, instance: started.instance, isWrite: true, until: Date().addingTimeInterval(times.answerWithin("")))
			}
			// It can't start after this, because Purist checks `startBy`.
			if Date() > startBy.addingTimeInterval(times.grace) { break }
			await pause(times.poll)
		}
		// The started file may be gone while Purist still remembers the request.
		if case .finished(let answer) = await exchange(RequestID(), "requests.state", ["id": .string(id.text)], isWrite: false, readOnly: true, cleanUp: true) {
			let state = answer.json
			switch state["state"]?.string {
			case "finished", "running":
				return await askState(id, instance: state["instance"]?.string ?? "", isWrite: true, until: Date().addingTimeInterval(times.answerWithin("")))
			default: break
			}
		}
		return .neverRan("It was not picked up by Obsidian.")
	}

	private func readResponse(_ id: RequestID, isWrite: Bool) -> CallOutcome? {
		guard spool.exists(id, .response) else { return nil }
		let started = spool.exists(id, .started)
		guard let data = try? Data(contentsOf: spool.url(id, .response)), let response = try? JSONDecoder().decode(BridgeResponse.self, from: data), response.id == id.text else {
			return .unknown("Purist’s answer could not be read.")
		}
		return BridgeRules.outcome(of: response, data: data, started: started, isWrite: isWrite)
	}

	private func exchange(_ id: RequestID, _ method: String, _ params: JSONValue, isWrite: Bool, readOnly: Bool, cleanUp: Bool = false) async -> CallOutcome {
		if let blocked { return .neverRan(blocked) }
		defer { if cleanUp { spool.remove(id) } }
		let startBy = Date().addingTimeInterval(times.startWithin)
		let request = BridgeRequest(
			id: id.text, vaultPath: instance.vault, startBy: Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(startBy),
			readOnly: readOnly, method: method, device: device, params: params)
		do { try spool.write(request, id) } catch { return .neverRan("The request could not be saved: \(error.localizedDescription)") }

		let said = Said()
		let stop = doorbell.ring(
			vaultName: instance.vaultName,
			code: "void app.plugins.plugins.purist.bridge.run(\"\(spool.base64url)\",\"\(id)\")"
		) { said.set($0, $1) }
		defer { stop() }

		var startedAt: Date?
		while true {
			// The response is looked for after the clock is read, so one that arrives in time is never missed.
			let now = Date()
			if startedAt == nil, spool.exists(id, .started) { startedAt = now }
			switch BridgeRules.next(hasResponse: spool.exists(id, .response), startedAt: startedAt, giveUpAt: startBy.addingTimeInterval(times.grace), now: now, answerWithin: times.answerWithin(method)) {
			case .readResponse:
				return readResponse(id, isWrite: isWrite) ?? .unknown("Purist’s answer could not be read.")
			case .neverRan:
				return .neverRan(Self.reason(said.value))
			case .late:
				guard isWrite, let started = spool.read(BridgeStarted.self, id, .started) else { return .unknown("Obsidian took too long to answer.") }
				return await askState(id, instance: started.instance, isWrite: true, until: Date().addingTimeInterval(times.answerWithin(method)))
			case .wait:
				// A read that failed to get through can be given up at once. A change waits until it can no longer start.
				if !isWrite, startedAt == nil, let value = said.value, Self.isFailure(value) { return .neverRan(Self.reason(value)) }
				await pause(times.poll)
			}
		}
	}

	private func askState(_ id: RequestID, instance: String, isWrite: Bool, until: Date) async -> CallOutcome {
		while true {
			if let done = readResponse(id, isWrite: isWrite) { return done }
			let asked = await exchange(RequestID(), "requests.state", ["id": .string(id.text)], isWrite: false, readOnly: true, cleanUp: true)
			guard case .finished(let answer) = asked else {
				return readResponse(id, isWrite: isWrite) ?? .unknown("Obsidian stopped answering before it said what became of this.")
			}
			if let outcome = BridgeRules.outcome(ofState: answer.json, askedInstance: instance, isWrite: isWrite) { return outcome }
			if Date() > until { return .unknown("Obsidian is still working on this and has not answered.") }
			await pause(min(1, times.poll * 100))
		}
	}

	private func pause(_ seconds: TimeInterval) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

	// MARK: Wording

	private final class Said: @unchecked Sendable {
		private let lock = NSLock()
		private var said: (Int32, String)?
		func set(_ code: Int32, _ text: String) { lock.withLock { said = (code, text) } }
		var value: (Int32, String)? { lock.withLock { said } }
	}

	/// The CLI exits 0 when the plugin is missing, and prints the error.
	static func isFailure(_ said: (Int32, String)) -> Bool {
		said.0 != 0 || reason(said) != unanswered
	}

	static let unanswered = "Obsidian did not answer in time."
	/// The reason given when no Obsidian is running, so the app can start it.
	public static let notRunning = "Obsidian is not running."

	/// Why Purist could not be reached, in words. Only for showing.
	static func reason(_ said: (Int32, String)?) -> String {
		guard let (code, text) = said else { return unanswered }
		let t = text.lowercased()
		if t.contains("unable to find obsidian") { return notRunning }
		if t.contains("command line interface is not enabled") || t.contains("cli is not enabled") || (t.contains("enable") && t.contains("command line")) {
			return "Obsidian’s command line interface is off. Turn it on in Obsidian’s settings, under General."
		}
		if t.contains("vault not found") { return "This vault is not open in Obsidian." }
		if t.contains("undefined") && (t.contains("bridge") || t.contains("purist")) { return "The Purist plugin is not on in this vault, or is too old." }
		if code == -1 { return text }
		return unanswered
	}
}

extension Bridge: Transport {
	public var source: String { instance.vault }
	public var words: Words { Words(device: "this Mac", peer: "Obsidian") }
	public var reusesKeys: Bool { false }
	public var sender: String { instance.vault }
	public func forget(_ id: RequestID) { spool.remove(id) }
	public func clean(keeping ids: Set<RequestID>) { spool.clean(keeping: ids) }
}
#endif
