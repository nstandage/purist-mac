import Foundation
import Testing
@testable import PuristCore

/// Stands in for Obsidian: answers through the spool files like the plugin's bridge.
final class FakeObsidian: Doorbell, @unchecked Sendable {
	enum Act {
		case answer(JSONValue)
		case refuse(PuristError)
		case fail(PuristError)
		case startOnly
		case silent
		case notRunning
		/// Starts, and answers after the caller has given up waiting.
		case late(JSONValue, after: TimeInterval)
		case garbage
	}
	let lock = NSLock()
	var acts: [String: [Act]] = [:]
	var calls: [BridgeRequest] = []
	var instance = "A"
	/// What `requests.state` says about anything but itself.
	var state: JSONValue = ["state": "never_ran"]
	var running = 0
	var overlapped = false

	func ring(vaultName: String, code: String, done: @escaping @Sendable (Int32, String) -> Void) -> @Sendable () -> Void {
		let parts = code.split(separator: "\"")
		var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
		while b64.count % 4 != 0 { b64 += "=" }
		let folder = String(decoding: Data(base64Encoded: b64)!, as: UTF8.self), id = String(parts[3])
		func write(_ kind: String, _ value: JSONValue) {
			try! JSONEncoder().encode(value).write(to: URL(fileURLWithPath: "\(folder)/\(id).\(kind).json"), options: .atomic)
		}
		let request = try! JSONDecoder().decode(BridgeRequest.self, from: Data(contentsOf: URL(fileURLWithPath: "\(folder)/\(id).request.json")))
		let act: Act = lock.withLock {
			calls.append(request)
			if request.method == "requests.state" {
				var s = state
				if case .object(var o) = s { o["instance"] = .string(instance); s = .object(o) }
				return .answer(s)
			}
			return acts[request.method]?.isEmpty == false ? acts[request.method]!.removeFirst() : .answer([:])
		}
		func error(_ e: PuristError) -> JSONValue {
			["protocol": 1, "id": .string(id), "instance": .string(instance), "ok": false, "error": try! JSONValue(encoding: e)]
		}
		func good(_ v: JSONValue) -> JSONValue { ["protocol": 1, "id": .string(id), "instance": .string(instance), "ok": true, "result": v] }
		let start: JSONValue = ["protocol": 1, "id": .string(id), "instance": .string(instance)]
		lock.withLock { running += 1; if running > 1 { overlapped = true } }
		DispatchQueue.global().asyncAfter(deadline: .now() + 0.005) { [self] in
			lock.withLock { running -= 1 }
			switch act {
			case .answer(let v): write("started", start); write("response", good(v)); done(0, "=> undefined")
			case .refuse(let e): write("response", error(e)); done(0, "=> undefined")
			case .fail(let e): write("started", start); write("response", error(e)); done(0, "")
			case .startOnly: write("started", start); done(0, "")
			case .silent: done(0, "")
			case .notRunning: done(1, "The CLI is unable to find Obsidian. Please make sure Obsidian is running and try again.")
			case .late(let v, let after):
				write("started", start)
				DispatchQueue.global().asyncAfter(deadline: .now() + after) { write("response", good(v)) }
			case .garbage:
				write("started", start)
				try! Data("{".utf8).write(to: URL(fileURLWithPath: "\(folder)/\(id).response.json"))
			}
		}
		return {}
	}
}

func temporaryFolder() -> URL {
	let url = FileManager.default.temporaryDirectory.appendingPathComponent("purist-tests-\(UUID().uuidString)")
	try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
	return url
}

func makeBridge(_ fake: FakeObsidian, folder: URL = temporaryFolder()) -> Bridge {
	var times = Bridge.Times()
	times.poll = 0.002
	times.startWithin = 0.08
	times.grace = 0.02
	times.answerWithin = { _ in 0.1 }
	let instance = Instance(kind: .real, home: "/nonexistent", vault: "/vaults/Some Vault")
	return Bridge(instance: instance, spool: try! Spool(folder: folder), doorbell: fake, device: "test", times: times)
}

@Suite struct BridgeTests {
	let fake = FakeObsidian()

	func write(_ act: FakeObsidian.Act) async -> CallOutcome {
		fake.acts["tasks.add"] = [act]
		return await makeBridge(fake).write(RequestID(), "tasks.add", ["fields": ["text": "x"]], readOnly: false)
	}

	@Test func sendsWhatTheProtocolAsksFor() async throws {
		let folder = temporaryFolder(), bridge = makeBridge(fake, folder: folder)
		guard case .finished = await bridge.read("status") else { Issue.record("not finished"); return }
		let r = try #require(fake.calls.first)
		#expect(r.protocol == 1 && r.vaultPath == "/vaults/Some Vault" && r.readOnly && r.method == "status" && r.id.count == 32)
		#expect(r.startBy.hasSuffix("Z") && r.startBy.contains("."))
		// Nothing is left behind, and the folder is private.
		#expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
		let mode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
		#expect(mode == 0o700)
	}

	@Test func aResultIsReadBack() async {
		guard case .finished(let answer) = await write(.answer(["changeId": "c-1"])) else { Issue.record("not finished"); return }
		#expect(answer.json["changeId"]?.string == "c-1")
	}

	@Test func aRefusalChangesNothing() async {
		let error = PuristError(code: "conflict", message: "Changed")
		#expect(await write(.fail(error)) == .rejected(error))
		let readOnly = PuristError(code: "read_only", message: "Off")
		#expect(await write(.refuse(readOnly)) == .rejected(readOnly))
	}

	@Test func arrivingTooLateMeansItNeverRan() async {
		#expect(await write(.refuse(PuristError(code: "obsidian_unavailable", message: "Too late", retryable: true))) == .neverRan("Too late"))
	}

	@Test func aFailureAfterStartingIsNotSafeToRepeat() async {
		for code in ["internal", "outcome_unknown"] {
			#expect(await write(.fail(PuristError(code: code, message: "?"))) == .unknown("?"))
		}
	}

	@Test func silenceMeansItNeverRan() async {
		#expect(await write(.silent) == .neverRan(Bridge.unanswered))
		// A change waits until it can no longer start, whatever the CLI says.
		let began = Date()
		#expect(await write(.notRunning) == .neverRan("Obsidian is not running."))
		#expect(Date().timeIntervalSince(began) > 0.09)
	}

	@Test func aReadGivesUpAsSoonAsTheCLIFails() async {
		fake.acts["status"] = [.notRunning]
		let began = Date()
		#expect(await makeBridge(fake).read("status") == .neverRan("Obsidian is not running."))
		#expect(Date().timeIntervalSince(began) < 0.07)
	}

	@Test func startedWithoutAnAnswerAsksWhatBecameOfIt() async {
		let done: JSONValue = ["protocol": 1, "id": "x", "instance": "A", "ok": true, "result": ["changeId": "c-9"]]
		fake.state = ["state": "finished", "response": done]
		guard case .finished(let a) = await write(.startOnly) else { Issue.record("not finished"); return }
		#expect(a.json["changeId"]?.string == "c-9")
		fake.state = ["state": "never_ran"]
		#expect(await write(.startOnly) == .neverRan("Purist never started it."))
		fake.state = ["state": "unknown"]
		guard case .unknown = await write(.startOnly) else { Issue.record("not unknown"); return }
		fake.state = ["state": "running"]
		guard case .unknown = await write(.startOnly) else { Issue.record("not unknown"); return }
	}

	@Test func aRestartedObsidianCannotSay() async {
		fake.acts["tasks.add"] = [.startOnly]
		fake.state = ["state": "never_ran"]
		let bridge = makeBridge(fake)
		async let outcome = bridge.write(RequestID(), "tasks.add", [:], readOnly: false)
		try? await Task.sleep(nanoseconds: 40_000_000)
		fake.lock.withLock { fake.instance = "B" }
		guard case .unknown = await outcome else { Issue.record("not unknown"); return }
	}

	@Test func anAnswerThatComesLateIsStillUsed() async {
		fake.state = ["state": "running"]
		guard case .finished(let a) = await write(.late(["changeId": "c-2"], after: 0.15)) else { Issue.record("not finished"); return }
		#expect(a.json["changeId"]?.string == "c-2")
	}

	@Test func anUnreadableAnswerIsUnknown() async {
		guard case .unknown = await write(.garbage) else { Issue.record("not unknown"); return }
	}

	@Test func oneAtATime() async {
		let bridge = makeBridge(fake)
		await withTaskGroup(of: Void.self) { group in
			for i in 0..<12 {
				group.addTask { _ = i % 2 == 0 ? await bridge.read("status") : await bridge.write(RequestID(), "tasks.edit", [:], readOnly: false) }
			}
		}
		#expect(fake.calls.count == 12)
		#expect(!fake.overlapped)
	}

	@Test func settlesWhatWasBeingSentWhenTheAppQuit() async throws {
		let folder = temporaryFolder(), bridge = makeBridge(fake, folder: folder)
		func file(_ id: RequestID, _ kind: String, _ v: JSONValue) throws {
			try JSONEncoder().encode(v).write(to: folder.appendingPathComponent("\(id).\(kind).json"))
		}
		let answered = RequestID()
		try file(answered, "started", ["id": .string(answered.text), "instance": "A"])
		try file(answered, "response", ["id": .string(answered.text), "instance": "A", "ok": true, "result": ["changeId": "c-3"]])
		guard case .finished = await bridge.settle(answered, sentAt: Date()) else { Issue.record("answered"); return }

		let started = RequestID()
		try file(started, "started", ["id": .string(started.text), "instance": "OLD"])
		guard case .unknown = await bridge.settle(started, sentAt: Date()) else { Issue.record("started"); return }

		// No files, and Purist has not heard of it.
		guard case .neverRan = await bridge.settle(RequestID(), sentAt: Date().addingTimeInterval(-60)) else { Issue.record("lost"); return }
		// No files, but Purist did it.
		fake.state = ["state": "finished", "response": ["id": "x", "instance": "A", "ok": true, "result": [:]]]
		guard case .finished = await bridge.settle(RequestID(), sentAt: Date().addingTimeInterval(-60)) else { Issue.record("remembered"); return }
	}

	@Test func cleaningKeepsWhatIsUnsettled() throws {
		let folder = temporaryFolder(), spool = try Spool(folder: folder)
		let keep = RequestID(), drop = RequestID()
		for id in [keep, drop] { try Data().write(to: spool.url(id, .started)) }
		spool.clean(keeping: [keep])
		#expect(spool.exists(keep, .started) && !spool.exists(drop, .started))
	}

	@Test func reasonsReadPlainly() {
		#expect(Bridge.reason((0, "Command line interface is not enabled. Please turn it on in Settings > General > Advanced.")).contains("is off"))
		#expect(Bridge.reason((0, "Vault not found.")).contains("not open"))
		#expect(Bridge.reason((0, "Error: Cannot read properties of undefined (reading 'bridge')")).contains("plugin"))
	}
}

@Suite struct InstanceTests {
	func setUp() throws -> (URL, TestInstanceConfig) {
		let root = URL(fileURLWithPath: Instance.realPath(temporaryFolder().path)!)
		let fm = FileManager.default
		for d in ["home", "profile", "vault/.obsidian", "other/.obsidian"] { try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
		try Data().write(to: root.appendingPathComponent("vault/.purist-synthetic"))
		try list(root, ["vault"])
		// A short HOME: the temporary folder is too long for a socket.
		let home = "/tmp/pt-\(UUID().uuidString.prefix(8))"
		try fm.createDirectory(atPath: home, withIntermediateDirectories: true)
		return (root, TestInstanceConfig(home: home, profile: root.appendingPathComponent("profile").path, vault: root.appendingPathComponent("vault").path))
	}
	func list(_ root: URL, _ vaults: [String]) throws {
		let json: JSONValue = ["vaults": .object(Dictionary(uniqueKeysWithValues: vaults.map { ($0, ["path": .string(root.appendingPathComponent($0).path)]) }))]
		try JSONEncoder().encode(json).write(to: root.appendingPathComponent("profile/obsidian.json"))
	}

	@Test func acceptsAMarkedVault() throws {
		let (_, c) = try setUp()
		let i = try Instance.test(c)
		#expect(i.environment["HOME"] == i.home && i.home != Instance.realHome() && i.vaultName == "vault")
	}
	@Test func refusesAnythingElse() throws {
		let (root, good) = try setUp()
		func refused(_ change: (inout TestInstanceConfig) -> Void) {
			var c = good
			change(&c)
			#expect(throws: InstanceError.self) { try Instance.test(c) }
		}
		refused { $0.home = Instance.realHome() }
		refused { $0.home = Instance.realHome().uppercased() }
		refused { $0.home = "relative" }
		refused { $0.home = "/nonexistent" }
		refused { $0.home = root.appendingPathComponent("home").path + String(repeating: "x", count: 100) }
		refused { $0.vault = root.appendingPathComponent("other").path }
		refused { $0.profile = Instance.realHome() + "/Library/Application Support" }
		try list(root, ["vault", "other"])
		refused { _ in }
		try list(root, ["other"])
		refused { _ in }
	}
}
