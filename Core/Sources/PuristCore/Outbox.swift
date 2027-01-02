import Foundation

/// One change on its way to Purist, kept on disk until its outcome is known.
public struct OutboxItem: Codable, Hashable, Sendable, Identifiable {
	public enum State: Codable, Hashable, Sendable {
		case waiting
		case sending(RequestID, Date)
		/// Purist refused it, or nobody knows whether it ran. Only a person can send it again.
		case attention(reason: String, unknown: RequestID?)
	}
	public var id = UUID()
	public var method: String
	public var params: JSONValue
	/// What was typed or which task it is about, for showing.
	public var title: String
	/// More of what was typed, one thing per line.
	public var detail: String
	public var createdAt = Date()
	/// Whether it may wait for Obsidian. Only quick adds and completions do.
	public var waits: Bool
	/// Holds something typed, so if it fails it is kept under Needs attention.
	public var keep: Bool?
	public var state = State.waiting
	public var attempts = 0
	/// What the server knows this change by. Kept for every automatic try, and given up when a person sends it again.
	public var key: RequestID?
	/// Since when it may have run without an answer. Sending it again with its key settles that.
	public var uncertainSince: Date?
	/// Who it was sent as then. Nobody else can settle it.
	public var sender: String?

	/// The entry keeps its ID, so the same one can't be queued twice.
	public init(entry e: Entry) {
		let r = e.request
		var lines = [e.destination.isList ? "List: \(e.destination.name)" : "Project: \(e.destination.name)"]
		if let h = e.heading { lines.append("Under: \(h.title)") }
		if !e.destination.isList {
			for (name, day) in [("Start", e.start.day), ("Due", e.due.day), ("Scheduled", e.scheduled.day)] { if let day { lines.append("\(name): \(day)") } }
			if !e.recurrence.isEmpty { lines.append("Repeat: \(e.recurrence)") }
			if e.priority != .none { lines.append("Priority: \(e.priority.title)") }
			if !e.note.isEmpty { lines.append("Note: \(e.note)") }
		}
		self.init(method: r.method, params: r.params, title: e.text, detail: lines.joined(separator: "\n"), waits: true)
		id = e.id
	}
	public init(method: String, params: JSONValue, title: String, detail: String = "", waits: Bool, keep: Bool = false) {
		self.method = method; self.params = params; self.title = title; self.detail = detail; self.waits = waits; self.keep = keep
	}
	public var needsAttention: Bool { if case .attention = state { return true }; return false }
	public var isUnknown: Bool { if case .attention(_, .some) = state { return true }; return false }
	public var reason: String? { if case .attention(let r, _) = state { return r }; return nil }
}

public enum WriteFailure: Error, Hashable, Sendable, LocalizedError {
	/// Nothing was changed, and Purist said why.
	case refused(PuristError)
	/// It never reached Purist.
	case notSent(String)
	/// It may have happened. It is listed under Needs attention.
	case unknown(String)
	/// It is kept, and will be sent when it can be.
	case queued(String)
	public var errorDescription: String? {
		switch self {
		case .queued(let why): why
		case .refused(let e): e.message
		case .notSent(let why): why
		case .unknown(let why): "\(why) Check the note before trying again."
		}
	}
}

/// Every change goes through here, one at a time and in order. Nothing is sent before it is on disk, and
/// nothing leaves the disk before its outcome is known.
@MainActor
public final class Outbox {
	public private(set) var items: [OutboxItem] = []
	/// Called when the list changes.
	public var onChange: () -> Void = {}
	/// Called with an item that has just been added to Needs attention.
	public var onAttention: (OutboxItem) -> Void = { _ in }
	/// Called with what a finished change returned.
	public var onFinished: (OutboxItem, Answer) -> Void = { _, _ in }
	/// Asked before a waiting change is sent. Returns why it can't be yet.
	public var ready: () async -> String? = { nil }
	/// While false, nothing is sent and everything waits.
	public var allowed: () -> Bool = { true }

	private let bridge: Transport
	private let file: URL
	private var waiters: [UUID: CheckedContinuation<Result<Answer, WriteFailure>, Never>] = [:]
	private var running: Task<Void, Never>?
	private var retry: Task<Void, Never>?
	private var settled = false
	/// Why the last change did not get through, while something waits.
	public private(set) var lastReason = ""
	/// The saved queue could not be read, so it was put aside and the app says so.
	public private(set) var unreadable: URL?
	let delays: [TimeInterval]
	/// How long a change someone is waiting for is tried again while nobody knows whether it ran.
	let giveUp: TimeInterval
	/// Why sending has stopped until something is put right, such as the token.
	public private(set) var halted: String?
	static let tooOld: TimeInterval = 29 * 86_400

	public init(bridge: Transport, file: URL, delays: [TimeInterval] = [1, 1, 1, 2, 2, 3, 5, 5, 10, 20, 30, 60, 120, 300], giveUp: TimeInterval = 90) {
		self.bridge = bridge
		self.file = file
		self.delays = delays
		self.giveUp = giveUp
		guard let data = try? Data(contentsOf: file) else { return }
		if let saved = try? JSONDecoder().decode([OutboxItem].self, from: data) { items = saved } else {
			let aside = file.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
			try? FileManager.default.moveItem(at: file, to: aside)
			unreadable = aside
		}
	}

	public var waiting: [OutboxItem] { items.filter { !$0.needsAttention } }
	public var attention: [OutboxItem] { items.filter(\.needsAttention) }

	private func save() throws {
		try PrivateFile.write(JSONEncoder().encode(items), to: file)
		onChange()
	}

	/// Saves changes to send later. Throws if they could not be saved, in which case none of them is kept.
	public func enqueue(_ new: [OutboxItem]) throws {
		let before = items
		items += new.filter { n in !items.contains { $0.id == n.id } }
		do { try save() } catch { items = before; throw error }
		run()
	}

	/// Makes a change now and waits for it. If Purist can't be reached it is dropped, unless it is one that waits: then the answer is `queued`.
	public func perform(_ item: OutboxItem) async -> Result<Answer, WriteFailure> {
		await withCheckedContinuation { done in
			waiters[item.id] = done
			do { try enqueue([item]) } catch {
				waiters[item.id] = nil
				done.resume(returning: .failure(.notSent("It could not be saved on \(bridge.words.device), so it was not sent: \(error.localizedDescription)")))
			}
		}
	}

	/// Sends again what a person has looked at. It is a new request.
	public func sendAgain(_ id: UUID) throws {
		guard let i = items.firstIndex(where: { $0.id == id }), items[i].needsAttention else { return }
		if case .attention(_, let old?) = items[i].state { bridge.forget(old) }
		var item = items.remove(at: i)
		item.state = .waiting
		item.attempts = 0
		// Another request. The old key would only bring back the old answer.
		item.key = nil
		item.uncertainSince = nil
		item.sender = nil
		item.createdAt = Date()
		item.waits = true
		items.append(item)
		try save()
		run()
	}
	/// Takes back a change that has not been sent yet. False if it is too late.
	public func withdraw(_ id: UUID) -> Bool {
		guard let i = items.firstIndex(where: { $0.id == id }), items[i].state == .waiting, items[i].uncertainSince == nil else { return false }
		let item = items.remove(at: i)
		do { try save() } catch { items.insert(item, at: i); return false }
		return true
	}
	public func dismiss(_ id: UUID) throws {
		guard let i = items.firstIndex(where: { $0.id == id }), items[i].needsAttention else { return }
		if case .attention(_, let old?) = items[i].state { bridge.forget(old) }
		items.remove(at: i)
		try save()
	}

	/// Starts sending, unless that is already going on. Safe to call at any time.
	public func run() {
		failures = 0
		halted = nil
		start()
	}
	private func start() {
		retry?.cancel()
		retry = nil
		guard running == nil else { return }
		running = Task {
			await loop()
			running = nil
			// Something may have been added while the loop was finishing.
			if retry == nil, next != nil, allowed(), halted == nil { start() }
		}
	}
	/// Until everything has been sent, or has to wait for something.
	public func settledForNow() async { await idle() }
	/// For tests.
	func idle() async { while let r = running { await r.value } }

	private var next: OutboxItem? { items.first { !$0.needsAttention } }

	private func loop() async {
		if !settled {
			// Before anything new: what became of what was being sent when the app last quit.
			for item in items {
				guard case .sending(let id, let at) = item.state else { continue }
				if bridge.reusesKeys {
					// Sent again below, with the same key, like any other that got no answer.
					update(item.id) { $0.state = .waiting; $0.key = id; $0.uncertainSince = $0.uncertainSince ?? at }
					continue
				}
				await finish(item.id, id, await bridge.settle(id, sentAt: at))
			}
			bridge.clean(keeping: Set(items.compactMap { if case .attention(_, let id?) = $0.state { return id }; return nil }))
			settled = true
		}
		await lookForLateAnswers()
		while let item = next {
			if let why = cannotSettle(item) {
				update(item.id) { $0.state = .attention(reason: why, unknown: item.key) }
				tellAttention(item.id)
				waiters.removeValue(forKey: item.id)?.resume(returning: .failure(.unknown(why)))
				continue
			}
			guard allowed() else {
				dropUnwaiting(.notSent("Changes to this vault are turned off in Settings."))
				return
			}
			if let why = await ready() {
				lastReason = why
				dropUnwaiting(.notSent(why))
				if next != nil { later(item.id) }
				return
			}
			if Date().timeIntervalSince(item.createdAt) > Self.tooOld {
				update(item.id) { $0.state = .attention(reason: "This has been waiting for over four weeks, so it was not sent by itself.", unknown: nil) }
				tellAttention(item.id)
				continue
			}
			let request = bridge.reusesKeys ? item.key ?? RequestID() : RequestID(), sender = bridge.sender
			guard update(item.id, { $0.state = .sending(request, Date()); $0.attempts += 1; if bridge.reusesKeys { $0.key = request; $0.sender = sender } }) else {
				// Not on disk, so it must not be sent.
				_ = update(item.id, { $0.state = .waiting })
				dropUnwaiting(.notSent("It could not be saved on \(bridge.words.device), so it was not sent."))
				if next != nil { later(item.id) }
				return
			}
			await finish(item.id, request, await bridge.write(request, item.method, item.params, readOnly: !allowed()))
			if let still = items.first(where: { $0.id == item.id }), still.state == .waiting {
				dropUnwaiting(.notSent(lastReason))
				return halted == nil ? later(item.id) : ()
			}
		}
	}

	/// Why what became of it can't be found out by sending it again, or nil.
	private func cannotSettle(_ item: OutboxItem) -> String? {
		guard let since = item.uncertainSince else { return nil }
		if item.sender != nil, item.sender != bridge.sender { return "The server was changed in Settings before this was answered. It may have been done." }
		if Date().timeIntervalSince(item.createdAt) > Self.tooOld { return "This has been waiting for over four weeks, so it was not sent again by itself. It may have been done." }
		if !item.waits, Date().timeIntervalSince(since) > giveUp { return "The server did not say whether this was done." }
		return nil
	}

	@discardableResult
	private func update(_ id: UUID, _ change: (inout OutboxItem) -> Void) -> Bool {
		guard let i = items.firstIndex(where: { $0.id == id }) else { return false }
		change(&items[i])
		return (try? save()) != nil
	}

	private func finish(_ id: UUID, _ request: RequestID, _ outcome: CallOutcome) async {
		guard let item = items.first(where: { $0.id == id }) else { return }
		var outcome = outcome
		if bridge.reusesKeys {
			if case .rejected(let e) = outcome, e.code == "unauthorized" { halted = e.message }
			if item.uncertainSince != nil {
				// An earlier try may have run. A refusal at the door says nothing about that one.
				switch outcome {
				case .neverRan(let why): outcome = .pending(why)
				case .rejected(let e) where ["read_only", "unauthorized"].contains(e.code): outcome = .pending(e.message)
				default: break
				}
			}
		}
		func answer(_ r: Result<Answer, WriteFailure>) { waiters.removeValue(forKey: id)?.resume(returning: r) }
		func remove() { items.removeAll { $0.id == id }; if (try? save()) != nil { bridge.forget(request) } }
		switch outcome {
		case .finished(let result):
			failures = 0
			remove()
			// Someone who waited for it sees to it themselves.
			if waiters[id] == nil || !item.waits { onFinished(item, result) }
			answer(.success(result))
		case .rejected(let error) where item.waits && (error.code == "read_only" || (error.code == "unauthorized" && bridge.reusesKeys)):
			lastReason = error.message
			if update(id, { $0.state = .waiting }) { bridge.forget(request) }
			answer(.failure(.queued(error.message)))
		case .rejected(let error):
			// Someone who is waiting is told now. Otherwise it is kept, with the reason.
			if waiters[id] != nil, item.keep != true {
				remove()
				answer(.failure(.refused(error)))
			} else {
				if update(id, { $0.state = .attention(reason: error.message, unknown: nil) }) { bridge.forget(request) }
				tellAttention(id)
				answer(.failure(.refused(error)))
			}
		case .neverRan(let why):
			lastReason = why
			if item.waits {
				if update(id, { $0.state = .waiting }) { bridge.forget(request) }
				answer(.failure(.queued(why)))
			} else {
				let lost = waiters[id] == nil
				if lost {
					// It was being made when the app quit. It never happened, and the person should know.
					if update(id, { $0.state = .attention(reason: "The app closed before this was sent. Nothing was changed.", unknown: nil) }) { bridge.forget(request) }
					tellAttention(id)
				} else if item.keep == true {
					if update(id, { $0.state = .attention(reason: why, unknown: nil) }) { bridge.forget(request) }
					tellAttention(id)
					answer(.failure(.notSent(why)))
				} else {
					remove()
					answer(.failure(.notSent(why)))
				}
			}
		case .pending(let why):
			lastReason = why
			update(id) { $0.state = .waiting; $0.uncertainSince = $0.uncertainSince ?? Date() }
			if item.waits { answer(.failure(.queued(why))) }
		case .unknown(let why):
			// The files stay: an answer may still come.
			update(id) { $0.state = .attention(reason: why, unknown: request) }
			tellAttention(id)
			answer(.failure(.unknown(why)))
		}
	}
	private func tellAttention(_ id: UUID) { if let now = items.first(where: { $0.id == id }) { onAttention(now) } }

	/// An answer that came after it was given up on settles the matter.
	private func lookForLateAnswers() async {
		for item in items {
			guard case .attention(_, let request?) = item.state, bridge.hasAnswer(request) else { continue }
			let outcome = await bridge.settle(request, sentAt: .distantPast)
			if case .unknown = outcome { continue }
			await finish(item.id, request, outcome)
		}
	}

	/// Changes that don't wait are given up when nothing can be sent.
	private func dropUnwaiting(_ why: WriteFailure) {
		for item in items where item.waits && item.state == .waiting { waiters.removeValue(forKey: item.id)?.resume(returning: .failure(.queued(why.localizedDescription))) }
		// One that may have run is kept until that is settled.
		let gone = items.filter { !$0.waits && $0.state == .waiting && $0.uncertainSince == nil }
		guard !gone.isEmpty else { return }
		items.removeAll { i in i.keep != true && gone.contains { $0.id == i.id } }
		for item in gone where item.keep == true { update(item.id) { $0.state = .attention(reason: why.localizedDescription, unknown: nil) }; tellAttention(item.id) }
		try? save()
		for item in gone { waiters.removeValue(forKey: item.id)?.resume(returning: .failure(why)) }
	}

	/// How many times in a row nothing got through. Starts again when something is added or a person asks.
	private var failures = 0

	private func later(_ id: UUID) {
		let wait = delays[min(failures, delays.count - 1)]
		failures += 1
		retry?.cancel()
		retry = Task { [weak self] in
			try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
			guard !Task.isCancelled else { return }
			self?.start()
		}
	}
}
