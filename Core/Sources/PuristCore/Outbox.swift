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
	public var errorDescription: String? {
		switch self {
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

	private let bridge: Bridge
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
	static let tooOld: TimeInterval = 29 * 86_400

	public init(bridge: Bridge, file: URL, delays: [TimeInterval] = [1, 1, 1, 2, 2, 3, 5, 5, 10, 20, 30, 60, 120, 300]) {
		self.bridge = bridge
		self.file = file
		self.delays = delays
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

	/// Makes a change now and waits for it. If Purist can't be reached it is dropped, not kept for later.
	public func perform(_ item: OutboxItem) async -> Result<Answer, WriteFailure> {
		await withCheckedContinuation { done in
			waiters[item.id] = done
			do { try enqueue([item]) } catch {
				waiters[item.id] = nil
				done.resume(returning: .failure(.notSent("It could not be saved on this Mac, so it was not sent: \(error.localizedDescription)")))
			}
		}
	}

	/// Sends again what a person has looked at. It is a new request.
	public func sendAgain(_ id: UUID) throws {
		guard let i = items.firstIndex(where: { $0.id == id }), items[i].needsAttention else { return }
		if case .attention(_, let old?) = items[i].state { bridge.spool.remove(old) }
		var item = items.remove(at: i)
		item.state = .waiting
		item.attempts = 0
		item.createdAt = Date()
		item.waits = true
		items.append(item)
		try save()
		run()
	}
	/// Takes back a change that has not been sent yet. False if it is too late.
	public func withdraw(_ id: UUID) -> Bool {
		guard let i = items.firstIndex(where: { $0.id == id }), items[i].state == .waiting else { return false }
		let item = items.remove(at: i)
		do { try save() } catch { items.insert(item, at: i); return false }
		return true
	}
	public func dismiss(_ id: UUID) throws {
		guard let i = items.firstIndex(where: { $0.id == id }), items[i].needsAttention else { return }
		if case .attention(_, let old?) = items[i].state { bridge.spool.remove(old) }
		items.remove(at: i)
		try save()
	}

	/// Starts sending, unless that is already going on. Safe to call at any time.
	public func run() {
		failures = 0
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
			if retry == nil, next != nil, allowed() { start() }
		}
	}
	/// For tests.
	func idle() async { while let r = running { await r.value } }

	private var next: OutboxItem? { items.first { !$0.needsAttention } }

	private func loop() async {
		if !settled {
			// Before anything new: what became of what was being sent when the app last quit.
			for item in items {
				guard case .sending(let id, let at) = item.state else { continue }
				await finish(item.id, id, await bridge.settle(id, sentAt: at))
			}
			bridge.spool.clean(keeping: Set(items.compactMap { if case .attention(_, let id?) = $0.state { return id }; return nil }))
			settled = true
		}
		await lookForLateAnswers()
		while let item = next {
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
			let request = RequestID()
			guard update(item.id, { $0.state = .sending(request, Date()); $0.attempts += 1 }) else {
				// Not on disk, so it must not be sent.
				_ = update(item.id, { $0.state = .waiting })
				dropUnwaiting(.notSent("It could not be saved on this Mac, so it was not sent."))
				if next != nil { later(item.id) }
				return
			}
			await finish(item.id, request, await bridge.write(request, item.method, item.params, readOnly: !allowed()))
			if let still = items.first(where: { $0.id == item.id }), still.state == .waiting {
				dropUnwaiting(.notSent(lastReason))
				return later(item.id)
			}
		}
	}

	@discardableResult
	private func update(_ id: UUID, _ change: (inout OutboxItem) -> Void) -> Bool {
		guard let i = items.firstIndex(where: { $0.id == id }) else { return false }
		change(&items[i])
		return (try? save()) != nil
	}

	private func finish(_ id: UUID, _ request: RequestID, _ outcome: CallOutcome) async {
		guard let item = items.first(where: { $0.id == id }) else { return }
		func answer(_ r: Result<Answer, WriteFailure>) { waiters.removeValue(forKey: id)?.resume(returning: r) }
		func remove() { items.removeAll { $0.id == id }; if (try? save()) != nil { bridge.spool.remove(request) } }
		switch outcome {
		case .finished(let result):
			failures = 0
			remove()
			onFinished(item, result)
			answer(.success(result))
		case .rejected(let error) where error.code == "read_only" && item.waits:
			lastReason = error.message
			if update(id, { $0.state = .waiting }) { bridge.spool.remove(request) }
		case .rejected(let error):
			// Someone who is waiting is told now. Otherwise it is kept, with the reason.
			if waiters[id] != nil, !item.waits, item.keep != true {
				remove()
				answer(.failure(.refused(error)))
			} else {
				if update(id, { $0.state = .attention(reason: error.message, unknown: nil) }) { bridge.spool.remove(request) }
				tellAttention(id)
				answer(.failure(.refused(error)))
			}
		case .neverRan(let why):
			lastReason = why
			if item.waits { if update(id, { $0.state = .waiting }) { bridge.spool.remove(request) } } else {
				let lost = waiters[id] == nil
				if lost {
					// It was being made when the app quit. It never happened, and the person should know.
					if update(id, { $0.state = .attention(reason: "The app closed before this was sent. Nothing was changed.", unknown: nil) }) { bridge.spool.remove(request) }
					tellAttention(id)
				} else if item.keep == true {
					if update(id, { $0.state = .attention(reason: why, unknown: nil) }) { bridge.spool.remove(request) }
					tellAttention(id)
					answer(.failure(.notSent(why)))
				} else {
					remove()
					answer(.failure(.notSent(why)))
				}
			}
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
		let gone = items.filter { !$0.waits && $0.state == .waiting }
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
