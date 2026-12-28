import Foundation

/// Any JSON. For params, and for values the app passes back without looking inside.
public enum JSONValue: Codable, Hashable, Sendable {
	case null
	case bool(Bool)
	case number(Double)
	case string(String)
	case array([JSONValue])
	case object([String: JSONValue])

	public init(from decoder: Decoder) throws {
		let c = try decoder.singleValueContainer()
		if c.decodeNil() { self = .null }
		else if let v = try? c.decode(Bool.self) { self = .bool(v) }
		else if let v = try? c.decode(Double.self) { self = .number(v) }
		else if let v = try? c.decode(String.self) { self = .string(v) }
		else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
		else { self = .object(try c.decode([String: JSONValue].self)) }
	}

	public func encode(to encoder: Encoder) throws {
		var c = encoder.singleValueContainer()
		switch self {
		case .null: try c.encodeNil()
		case .bool(let v): try c.encode(v)
		case .number(let v):
			if let i = Int64(exactly: v) { try c.encode(i) } else { try c.encode(v) }
		case .string(let v): try c.encode(v)
		case .array(let v): try c.encode(v)
		case .object(let v): try c.encode(v)
		}
	}

	public subscript(key: String) -> JSONValue? {
		if case .object(let o) = self { return o[key] }
		return nil
	}
	public var string: String? { if case .string(let s) = self { return s }; return nil }
	public var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
	public var isNull: Bool { self == .null }

	public init<T: Encodable>(encoding value: T) throws {
		self = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
	}
	public func decode<T: Decodable>(_ type: T.Type) throws -> T {
		try JSONDecoder().decode(type, from: JSONEncoder().encode(self))
	}
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
	ExpressibleByNilLiteral, ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral
{
	public init(stringLiteral value: String) { self = .string(value) }
	public init(booleanLiteral value: Bool) { self = .bool(value) }
	public init(integerLiteral value: Int) { self = .number(Double(value)) }
	public init(nilLiteral: ()) { self = .null }
	public init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(Dictionary(elements) { $1 }) }
	public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
}

extension Optional where Wrapped == String {
	/// The text, or JSON null.
	public var json: JSONValue { map(JSONValue.string) ?? .null }
}
