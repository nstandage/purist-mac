import Foundation

/// A failure Purist reported, with its code.
public struct PuristError: Codable, Hashable, Error, LocalizedError, Sendable {
	public var code: String
	public var message: String
	public var retryable: Bool
	public var details: JSONValue?
	public init(code: String, message: String, retryable: Bool = false, details: JSONValue? = nil) {
		self.code = code; self.message = message; self.retryable = retryable; self.details = details
	}
	public var errorDescription: String? { message }
}

/// A result, kept as the bytes Purist wrote until someone knows what to read it as.
public struct Answer: Hashable, Sendable {
	private let response: Data
	init(response: Data) { self.response = response }
	/// A result on its own, as the server sends it. Nil if it isn't JSON.
	init?(body: Data) {
		guard (try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed)) != nil else { return nil }
		response = Data("{\"result\":".utf8) + body + Data("}".utf8)
	}
	public init(_ result: JSONValue) { response = (try? JSONEncoder().encode(["result": result])) ?? Data() }

	private struct Envelope<T: Decodable>: Decodable { var result: T }
	public func decode<T: Decodable>(_ type: T.Type) throws -> T { try JSONDecoder().decode(Envelope<T>.self, from: response).result }
	public var json: JSONValue { (try? decode(JSONValue.self)) ?? .null }
}

/// What became of a request. The difference between `neverRan` and `unknown` decides whether it may be sent again.
public enum CallOutcome: Hashable, Sendable {
	/// It ran, and this is the result.
	case finished(Answer)
	/// Purist refused it or it failed, and nothing was changed.
	case rejected(PuristError)
	/// It provably never started, so sending it again is safe.
	case neverRan(String)
	/// It may have run. Never send it again without a person checking.
	case unknown(String)
	/// It may have run, or be running, and sending it again with the same key settles it. Only for a transport that reuses keys.
	case pending(String)
}

struct BridgeRequest: Codable {
	static let protocolVersion = 1
	var `protocol` = BridgeRequest.protocolVersion
	var id: String
	var vaultPath: String
	var startBy: String
	var readOnly: Bool
	var method: String
	var device: String
	var params: JSONValue
}

struct BridgeResponse: Codable {
	var id: String
	var instance: String
	var ok: Bool
	var error: PuristError?
}

struct BridgeStarted: Codable {
	var id: String
	var instance: String
}

public struct RequestID: Hashable, Codable, Sendable, CustomStringConvertible {
	public let text: String
	public init() {
		text = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
	}
	public init?(_ text: String) {
		guard text.count == 32, text.allSatisfy({ $0.isASCII && ($0.isNumber || ("a"..."f").contains($0)) }) else { return nil }
		self.text = text
	}
	public init(from decoder: Decoder) throws {
		let c = try decoder.singleValueContainer()
		guard let id = RequestID(try c.decode(String.self)) else {
			throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not a request id")
		}
		self = id
	}
	public func encode(to encoder: Encoder) throws {
		var c = encoder.singleValueContainer()
		try c.encode(text)
	}
	public var description: String { text }
	/// The same ID as a UUID, for the server.
	public var uuid: String {
		let t = Array(text)
		return [t[0..<8], t[8..<12], t[12..<16], t[16..<20], t[20..<32]].map { String($0) }.joined(separator: "-")
	}
}

/// The protocol's rules, apart from any files or time, so every state can be tested.
enum BridgeRules {
	/// How long after `startBy` a request without a started file is given up as never run.
	static let grace: TimeInterval = 1
	static let startWithin: TimeInterval = 5

	static func answerWithin(_ method: String) -> TimeInterval {
		method == "projects.create" || method == "tasks.toProject" ? 40 : 15
	}

	enum Next: Equatable { case wait, readResponse, neverRan, late }

	/// What to do next, given which files there are. After `giveUpAt` Purist would refuse to start it.
	static func next(hasResponse: Bool, startedAt: Date?, giveUpAt: Date, now: Date, answerWithin: TimeInterval) -> Next {
		// First: a refused request is answered without a started file.
		if hasResponse { return .readResponse }
		if let startedAt { return now > startedAt.addingTimeInterval(answerWithin) ? .late : .wait }
		return now > giveUpAt ? .neverRan : .wait
	}

	/// Reads a response. `started` is whether Purist began the work before answering.
	static func outcome(of response: BridgeResponse, data: Data, started: Bool, isWrite: Bool) -> CallOutcome {
		if response.ok { return .finished(Answer(response: data)) }
		let error = response.error ?? PuristError(code: "internal", message: "Purist gave no reason.")
		// The answer to a request that was refused before it began, but could be sent again.
		if !started, error.code == "obsidian_unavailable" { return .neverRan(error.message) }
		// These do not say whether anything was written.
		if isWrite, started, error.code == "internal" || error.code == "outcome_unknown" { return .unknown(error.message) }
		return .rejected(error)
	}

	/// Reads the answer to `requests.state` about a request that got no response.
	static func outcome(ofState state: JSONValue, askedInstance: String, isWrite: Bool) -> CallOutcome? {
		guard state["instance"]?.string == askedInstance else {
			return .unknown("Obsidian was restarted before it answered.")
		}
		switch state["state"]?.string {
		case "finished":
			guard let stored = state["response"], let data = try? JSONEncoder().encode(stored), let response = try? stored.decode(BridgeResponse.self) else { return .unknown("Purist’s answer could not be read.") }
			return outcome(of: response, data: data, started: true, isWrite: isWrite)
		case "running": return nil
		case "never_ran": return .neverRan("Purist never started it.")
		default: return .unknown("Purist no longer knows what became of it.")
		}
	}
}
