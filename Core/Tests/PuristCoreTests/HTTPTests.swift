import Foundation
import Testing
@testable import PuristCore

/// Stands in for purist-server: remembers keys per token, and compares the bytes of a body that comes back.
final class FakeServer: @unchecked Sendable {
	enum Act {
		case answer(JSONValue)
		case error(Int, String, String)
		case raw(Int, String)
		/// It never gets there.
		case fail(URLError.Code)
		/// It does the work, and the answer is lost.
		case doneButLost(URLError.Code)
		case redirect
	}
	struct Seen { var verb: String; var path: String; var headers: [String: String]; var body: Data
		var key: String? { headers["Idempotency-Key"] }
		var json: JSONValue { (try? JSONDecoder().decode(JSONValue.self, from: body)) ?? .null }
	}
	let lock = NSLock()
	/// What to do for the next calls to a path, in order. After that it answers `{}`.
	var acts: [String: [Act]] = [:]
	var seen: [Seen] = []
	/// How often each change was really made.
	var done: [String: Int] = [:]
	private var journal: [String: (body: Data, answer: JSONValue)] = [:]
	var vault = "test-vault"
	var snapshotTag = "\"one\""
	var snapshot: JSONValue = ["n": 1]
	let id = UUID().uuidString

	var status: JSONValue { ["server": ["version": "1", "instance": "dev"], "vault": ["name": .string(vault)], "writesEnabled": true, "health": ["state": "ok", "detail": ""], "purist": .null] }
	func posts(_ path: String) -> [Seen] { lock.withLock { seen.filter { $0.path == path && $0.verb != "GET" } } }

	func handle(_ s: Seen) -> (Int, [String: String], Data)? {
		lock.withLock {
			seen.append(s)
			func json(_ status: Int, _ v: JSONValue, _ h: [String: String] = [:]) -> (Int, [String: String], Data) { (status, h, try! JSONEncoder().encode(v)) }
			func error(_ status: Int, _ code: String, _ message: String) -> (Int, [String: String], Data) { json(status, ["error": ["code": .string(code), "message": .string(message), "retryable": false, "details": .null]]) }
			let act = acts[s.path]?.isEmpty == false ? acts[s.path]!.removeFirst() : nil
			func run(_ answer: JSONValue) -> (Int, [String: String], Data) {
				if let key = s.key.map({ "\(s.headers["Authorization"] ?? "")|\($0)" }) {
					if let was = journal[key] { return was.body == s.body ? json(200, was.answer, ["Idempotency-Replayed": "true"]) : error(422, "key_reused", "Another body") }
					journal[key] = (s.body, answer)
					done[s.path, default: 0] += 1
				}
				return json(200, answer)
			}
			switch act {
			case .answer(let v): return run(v)
			case .error(let status, let code, let message): return error(status, code, message)
			case .raw(let status, let text): return (status, [:], Data(text.utf8))
			case .fail(let code): failure = code; return nil
			case .doneButLost(let code): _ = run(["changeId": "c-lost"]); failure = code; return nil
			case .redirect: return (302, ["Location": "https://elsewhere.test/v1/snapshot"], Data())
			case nil: break
			}
			if s.path == "/v1/status" { return json(200, status) }
			if s.path == "/v1/snapshot" {
				if s.headers["If-None-Match"] == snapshotTag { return (304, ["ETag": snapshotTag], Data()) }
				return json(200, snapshot, ["ETag": snapshotTag])
			}
			return run(["changeId": "c-1"])
		}
	}
	var failure: URLError.Code = .unknown

	nonisolated(unsafe) static var all: [String: FakeServer] = [:]
	static let allLock = NSLock()
	var access: ServerAccess { ServerAccess(address: URL(string: "https://\(id.lowercased()).test")!, token: "t") }
	func client(only: Set<String>? = nil, access: ServerAccess? = nil) -> HTTPClient {
		Self.allLock.withLock { Self.all[id.lowercased() + ".test"] = self }
		let c = URLSessionConfiguration.ephemeral
		c.protocolClasses = [Stub.self]
		return HTTPClient(access: access ?? self.access, words: Words(device: "this iPhone", peer: "Purist"), onlyVaults: only, configuration: c)
	}
}

final class Stub: URLProtocol, @unchecked Sendable {
	override class func canInit(with request: URLRequest) -> Bool { true }
	override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
	override func stopLoading() {}
	override func startLoading() {
		var body = request.httpBody ?? Data()
		if let s = request.httpBodyStream {
			s.open()
			var buffer = [UInt8](repeating: 0, count: 65_536)
			while case let n = s.read(&buffer, maxLength: buffer.count), n > 0 { body.append(contentsOf: buffer[..<n]) }
			s.close()
		}
		guard let server = FakeServer.allLock.withLock({ FakeServer.all[request.url!.host()!] }) else {
			client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost)); return
		}
		guard let (status, headers, data) = server.handle(.init(verb: request.httpMethod!, path: request.url!.path(percentEncoded: true), headers: request.allHTTPHeaderFields ?? [:], body: body)) else {
			client?.urlProtocol(self, didFailWithError: URLError(server.failure)); return
		}
		let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
		if status == 302 { client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: headers["Location"]!)!), redirectResponse: response) }
		client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
		client?.urlProtocol(self, didLoad: data)
		client?.urlProtocolDidFinishLoading(self)
	}
}

@Suite struct HTTPClientTests {
	let server = FakeServer()
	func write(_ act: FakeServer.Act) async -> CallOutcome {
		server.acts["/v1/tasks"] = [act]
		return await server.client().write(RequestID(), "tasks.add", ["fields": ["text": "x"]], readOnly: false)
	}

	@Test func sendsWhatTheServerAsksFor() async throws {
		let id = RequestID()
		guard case .finished(let a) = await server.client().write(id, "tasks.add", ["projectPath": .null, "fields": ["text": "a/b é"]], readOnly: false) else { Issue.record("not finished"); return }
		#expect(a.json["changeId"]?.string == "c-1")
		let s = try #require(server.seen.first)
		#expect(s.verb == "POST" && s.headers["Authorization"] == "Bearer t" && s.headers["Content-Type"] == "application/json")
		#expect(s.key == id.uuid && UUID(uuidString: id.uuid) != nil && id.uuid.count == 36)
		#expect(String(decoding: s.body, as: UTF8.self) == #"{"fields":{"text":"a/b é"},"projectPath":null}"#)
	}
	@Test func everyErrorCode() async {
		func e(_ status: Int, _ code: String) async -> CallOutcome { await write(.error(status, code, "why")) }
		for (status, code) in [(400, "bad_request"), (401, "unauthorized"), (403, "read_only"), (404, "not_found"), (409, "conflict"), (409, "has_children"), (409, "has_dependents"), (409, "project_exists"), (410, "undo_expired"), (412, "perspective_changed"), (422, "invalid_task"), (422, "invalid_query"), (422, "invalid_project"), (422, "key_reused"), (501, "project_creation_not_ready"), (502, "project_setup_failed")] {
			guard case .rejected(let got) = await e(status, code) else { Issue.record("\(code)"); continue }
			#expect(got.code == code && got.message == "why")
		}
		#expect(await e(409, "in_progress") == .pending("why"))
		#expect(await e(503, "obsidian_unavailable") == .neverRan("why"))
		#expect(await e(409, "outcome_unknown") == .unknown("why"))
		#expect(await e(500, "internal") == .unknown("why"))
	}
	@Test func whatIsNotFromTheServer() async {
		for status in [502, 504] { guard case .pending = await write(.raw(status, "<html>")) else { Issue.record("\(status)"); continue } }
		guard case .neverRan = await write(.raw(404, "<html>")) else { Issue.record("404"); return }
		// A page where an answer should be proves nothing.
		guard case .pending = await write(.raw(200, "<html>Sign in</html>")) else { Issue.record("200"); return }
	}
	@Test func whatTheNetworkSays() async {
		for code in [URLError.Code.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .secureConnectionFailed] {
			guard case .neverRan = await write(.fail(code)) else { Issue.record("\(code)"); continue }
		}
		for code in [URLError.Code.timedOut, .networkConnectionLost, .badServerResponse] {
			guard case .pending = await write(.fail(code)) else { Issue.record("\(code)"); continue }
		}
	}
	@Test func aReadCanAlwaysBeMadeAgain() async {
		for act in [FakeServer.Act.fail(.timedOut), .error(500, "internal", "x"), .raw(502, "")] {
			server.acts["/v1/snapshot"] = [act]
			guard case .neverRan = await server.client().read("snapshot") else { Issue.record("\(act)"); continue }
		}
	}
	@Test func anUnchangedSnapshotIsTheLastOne() async {
		let c = server.client()
		guard case .finished(let a) = await c.read("snapshot"), case .finished(let b) = await c.read("snapshot") else { Issue.record("no"); return }
		#expect(a == b && a.json == ["n": 1])
		#expect(server.seen[0].headers["If-None-Match"] == nil && server.seen[1].headers["If-None-Match"] == "\"one\"")
		server.lock.withLock { server.snapshotTag = "\"two\""; server.snapshot = ["n": 2] }
		guard case .finished(let d) = await c.read("snapshot") else { Issue.record("no"); return }
		#expect(d.json == ["n": 2])
		// Another token: nothing is held for it.
		c.access = ServerAccess(address: server.access.address, token: "u")
		_ = await c.read("snapshot")
		#expect(server.seen.last?.headers["If-None-Match"] == nil)
	}
	@Test func theTokenIsNotTakenElsewhere() async {
		server.acts["/v1/snapshot"] = [.redirect]
		guard case .neverRan = await server.client().read("snapshot") else { Issue.record("followed"); return }
		#expect(server.seen.count == 1)
	}
	@Test func aDevelopmentBuildRefusesARealVault() async {
		server.vault = "Notes"
		let c = server.client(only: ["test-vault"])
		guard case .neverRan(let why) = await c.read("snapshot") else { Issue.record("read"); return }
		#expect(why.contains("test vault"))
		guard case .neverRan = await c.write(RequestID(), "tasks.add", [:], readOnly: false) else { Issue.record("wrote"); return }
		#expect(Set(server.seen.map(\.path)) == ["/v1/status"])
		server.vault = "test-vault"
		guard case .finished = await c.read("snapshot") else { Issue.record("refused"); return }
	}
	@Test func perspectivesAndUndo() async {
		let c = server.client()
		_ = await c.write(RequestID(), "perspectives.update", ["id": "a b/c", "ifMatch": "r1", "perspective": ["name": "N"]], readOnly: false)
		_ = await c.write(RequestID(), "perspectives.delete", ["id": "p", "ifMatch": "r2"], readOnly: false)
		_ = await c.write(RequestID(), "perspectives.create", ["perspective": ["name": "N"]], readOnly: false)
		_ = await c.write(RequestID(), "changes.undo", ["id": "c-1"], readOnly: false)
		let s = server.seen
		#expect(s.map { "\($0.verb) \($0.path)" } == ["PUT /v1/perspectives/a%20b%2Fc", "DELETE /v1/perspectives/p", "POST /v1/perspectives", "POST /v1/changes/c-1/undo"])
		#expect(s[0].headers["If-Match"] == "\"r1\"" && s[1].headers["If-Match"] == "\"r2\"")
		#expect(s[0].json == ["name": "N"] && s[2].json == ["name": "N"] && s[1].body.isEmpty && s[3].body.isEmpty)
	}
	@Test func addresses() {
		func ok(_ s: String, _ i: Bool = false) -> String? { try? ServerAccess.address(s, insecure: i).get().absoluteString }
		#expect(ok(" name.tail.ts.net ") == "https://name.tail.ts.net")
		#expect(ok("https://Name.tail.ts.net/v1/status?x#y") == "https://name.tail.ts.net")
		#expect(ok("http://127.0.0.1:8799", true) == "http://127.0.0.1:8799")
		for bad in ["", "http://name.ts.net", "http://127.0.0.1:8799", "https://u:p@name.ts.net", "ftp://x"] { #expect(ok(bad) == nil) }
		#expect(ok("http://example.com", true) == nil)
	}
}

@MainActor @Suite struct HTTPOutboxTests {
	let server = FakeServer()
	let folder = temporaryFolder()
	var file: URL { folder.appendingPathComponent("outbox.json") }
	func make(giveUp: TimeInterval = 90, token: String = "t") -> Outbox { Outbox(bridge: server.client(access: ServerAccess(address: server.access.address, token: token)), file: file, delays: [0.02], giveUp: giveUp) }
	func add(_ text: String, waits: Bool = true, keep: Bool = false) -> OutboxItem { OutboxItem(method: "tasks.add", params: ["fields": ["text": .string(text)], "projectPath": .null], title: text, waits: waits, keep: keep) }
	func settle(_ box: Outbox) async { for _ in 0..<400 { await box.idle(); if box.waiting.isEmpty { return }; try? await Task.sleep(nanoseconds: 5_000_000) } }
	var sent: [FakeServer.Seen] { server.posts("/v1/tasks") }

	@Test func oneKeyForEveryAutomaticTry() async throws {
		server.acts["/v1/tasks"] = [.fail(.cannotConnectToHost), .error(503, "obsidian_unavailable", "x"), .doneButLost(.networkConnectionLost), .error(409, "in_progress", "x"), .error(403, "read_only", "x")]
		let box = make()
		try box.enqueue([add("a"), add("b")])
		await settle(box)
		#expect(box.items.isEmpty && server.done["/v1/tasks"] == 2)
		#expect(sent.count == 7 && Set(sent.prefix(6).map(\.key)).count == 1 && Set(sent.prefix(6).map(\.body)).count == 1 && sent[6].key != sent[0].key)
	}
	@Test func killedWhileSending() async throws {
		// It was done, but the app was closed before it heard.
		var item = add("a")
		let key = RequestID()
		item.state = .sending(key, Date())
		item.key = key
		_ = await server.client().write(key, item.method, item.params, readOnly: false)
		try JSONEncoder().encode([item]).write(to: file)
		let box = make()
		box.run()
		await settle(box)
		#expect(box.items.isEmpty && server.done["/v1/tasks"] == 1 && sent.count == 2 && sent[0].body == sent[1].body)
	}
	@Test func someoneWaitingGetsTheAnswerAfterALostOne() async {
		server.acts["/v1/tasks"] = [.doneButLost(.timedOut)]
		let box = make()
		guard case .success(let a) = await box.perform(add("a", waits: false)) else { Issue.record("no"); return }
		#expect(a.json["changeId"]?.string == "c-lost" && server.done["/v1/tasks"] == 1)
	}
	@Test func whatCannotWaitIsGivenUpAsUnknown() async {
		server.acts["/v1/tasks"] = [.doneButLost(.timedOut)] + Array(repeating: .fail(.cannotConnectToHost), count: 200)
		let box = make(giveUp: 0.1)
		guard case .failure(.unknown) = await box.perform(add("a", waits: false)) else { Issue.record("no"); return }
		#expect(box.attention.first?.isUnknown == true && Set(sent.map(\.key)).count == 1)
	}
	@Test func whatNeverLeftIsDroppedAtOnce() async {
		server.acts["/v1/tasks"] = [.fail(.cannotConnectToHost)]
		let box = make()
		guard case .failure(.notSent) = await box.perform(add("a", waits: false)) else { Issue.record("no"); return }
		#expect(box.items.isEmpty)
	}
	@Test func whatWaitsIsQueuedNotSentAnew() async {
		server.acts["/v1/tasks"] = [.doneButLost(.timedOut)]
		let box = make()
		guard case .failure(.queued) = await box.perform(add("a")) else { Issue.record("no"); return }
		#expect(box.waiting.count == 1 && !box.withdraw(box.waiting[0].id))
		await settle(box)
		#expect(server.done["/v1/tasks"] == 1 && box.items.isEmpty)
	}
	@Test func unknownIsNeverSentAgainByItself() async throws {
		for (status, code) in [(409, "outcome_unknown"), (500, "internal")] {
			server.acts["/v1/tasks"] = [.error(status, code, "x")]
			let box = make()
			try box.enqueue([add("a")])
			await settle(box)
			box.run()
			await box.idle()
			#expect(box.attention.first?.isUnknown == true)
			let before = sent.count, old = sent.last?.key
			// A person may, and it is a new action.
			try box.sendAgain(box.attention[0].id)
			await settle(box)
			#expect(sent.count == before + 1 && sent.last?.key != old && box.items.isEmpty)
		}
	}
	@Test func aBadTokenStopsTheQueue() async throws {
		server.acts["/v1/tasks"] = [.error(401, "unauthorized", "Bad token")]
		let box = make()
		try box.enqueue([add("a"), add("b")])
		await box.idle()
		try await Task.sleep(nanoseconds: 100_000_000)
		#expect(box.halted == "Bad token" && box.waiting.count == 2 && sent.count == 1)
		box.run()
		await settle(box)
		#expect(box.items.isEmpty && server.done["/v1/tasks"] == 2)
	}
	@Test func anotherTokenCannotSettleIt() async throws {
		server.acts["/v1/tasks"] = [.doneButLost(.timedOut)]
		var box = make()
		guard case .failure(.queued) = await box.perform(add("a")) else { Issue.record("no"); return }
		box = make(token: "other")
		box.run()
		await settle(box)
		#expect(box.attention.first?.isUnknown == true && server.done["/v1/tasks"] == 1)
	}
	@Test func anOldUncertainOneIsNotSent() async throws {
		var item = add("a")
		item.createdAt = Date().addingTimeInterval(-30 * 86_400)
		item.key = RequestID(); item.uncertainSince = item.createdAt
		let box = make()
		try box.enqueue([item])
		await box.idle()
		#expect(sent.isEmpty && box.attention.first?.isUnknown == true)
	}
	@Test func aQueueFromBeforeKeysCanBeRead() throws {
		let old = #"[{"id":"\#(UUID().uuidString)","method":"tasks.add","params":{},"title":"t","detail":"","createdAt":1,"waits":true,"state":{"waiting":{}},"attempts":0}]"#
		#expect(try JSONDecoder().decode([OutboxItem].self, from: Data(old.utf8)).count == 1)
	}

	// MARK: Sharing

	@Test func sharedAndSent() async throws {
		let share = ShareBox(folder: folder.appendingPathComponent("share")), item = ShareBox.item(title: "Page", note: "https://example.com")
		try share.save(item)
		#expect(await share.send(item, with: server.client()))
		#expect(try FileManager.default.contentsOfDirectory(atPath: share.folder.path).isEmpty)
		#expect(sent[0].json == ["fields": ["text": "Page"], "projectPath": .null, "notes": "https://example.com"])
	}
	@Test func sharedWithoutAnAnswerIsAddedOnce() async throws {
		let share = ShareBox(folder: folder.appendingPathComponent("share")), item = ShareBox.item(title: "Page", note: "n")
		server.acts["/v1/tasks"] = [.doneButLost(.timedOut)]
		try share.save(item)
		#expect(await !share.send(item, with: server.client()))
		let box = make()
		#expect(share.adopt(into: box).isEmpty)
		await settle(box)
		#expect(server.done["/v1/tasks"] == 1 && sent.count == 2 && sent[0].key == sent[1].key && box.items.isEmpty)
		#expect(try FileManager.default.contentsOfDirectory(atPath: share.folder.path).isEmpty)
	}
	@Test func sharedAndRefusedNeedsAttention() async throws {
		let share = ShareBox(folder: folder.appendingPathComponent("share")), item = ShareBox.item(title: "Page", note: "n")
		server.acts["/v1/tasks"] = [.error(422, "invalid_task", "No")]
		try share.save(item)
		#expect(await !share.send(item, with: server.client()))
		let box = make()
		_ = share.adopt(into: box)
		await box.idle()
		#expect(box.attention.first?.reason == "No" && sent.count == 1)
	}
	@Test func anUnreadableSharedFileIsKept() throws {
		let share = ShareBox(folder: folder.appendingPathComponent("share"))
		try PrivateFile.write(Data("{".utf8), to: share.folder.appendingPathComponent("x.json"))
		#expect(share.adopt(into: make()).count == 1)
		#expect(try FileManager.default.contentsOfDirectory(atPath: share.folder.path) == ["x.json.unreadable"])
	}
}

/// Needs nothing but a running development server on the test vault:
///   PURIST_SERVER=http://127.0.0.1:8799 PURIST_TOKEN=... swift test --filter LiveServerTests
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PURIST_TOKEN"] != nil)) struct LiveServerTests {
	@Test func theSnapshotAndStatusCanBeRead() async throws {
		let env = ProcessInfo.processInfo.environment
		let access = ServerAccess(address: try ServerAccess.address(env["PURIST_SERVER"] ?? "http://127.0.0.1:8799", insecure: true).get(), token: env["PURIST_TOKEN"]!)
		let c = HTTPClient(access: access, words: Words(device: "", peer: ""), onlyVaults: ["test-vault"])
		let status = try await c.status(of: access).get()
		#expect(status.problem == nil)
		guard case .finished(let a) = await c.read("snapshot"), case .finished(let b) = await c.read("snapshot") else { Issue.record("no snapshot"); return }
		let s = try a.decode(Snapshot.self)
		#expect(a == b && !s.tasks.isEmpty && !s.projects.isEmpty)
	}
}
