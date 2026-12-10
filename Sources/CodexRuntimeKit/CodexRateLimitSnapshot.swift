import Foundation

/// One rate-limit window from Codex's `RateLimitWindow` (Phase 7d).
public struct CodexRateLimitWindow: Sendable, Equatable {
	public let usedPercent: Int
	public let windowDurationMinutes: Int?
	public let resetsAt: Date?

	public init(usedPercent: Int, windowDurationMinutes: Int?, resetsAt: Date?) {
		self.usedPercent = usedPercent
		self.windowDurationMinutes = windowDurationMinutes
		self.resetsAt = resetsAt
	}
}

/// Codex's `RateLimitSnapshot`, from `account/rateLimits/updated` or the
/// `account/rateLimits/read` response. Updates are sparse: a nil here means
/// "not in this message", not "cleared".
public struct CodexRateLimitSnapshot: Sendable, Equatable {
	public let limitID: String?
	public let primary: CodexRateLimitWindow?
	public let secondary: CodexRateLimitWindow?
	/// A `RateLimitReachedType` raw value, such as `rate_limit_reached`.
	public let reachedType: String?

	public init(limitID: String?, primary: CodexRateLimitWindow?, secondary: CodexRateLimitWindow?, reachedType: String?) {
		self.limitID = limitID
		self.primary = primary
		self.secondary = secondary
		self.reachedType = reachedType
	}
}

extension CodexNotificationInterpreter {
	/// Reads `params["rateLimits"]`, or `params` itself when it is a bare snapshot.
	/// Nil when neither window has a `usedPercent` and nothing was reached.
	public static func parseRateLimitSnapshot(from params: [String: Any]) -> CodexRateLimitSnapshot? {
		let object: [String: Any]
		if let nested = params["rateLimits"] {
			guard let dictionary = nested as? [String: Any] else { return nil }
			object = dictionary
		} else {
			object = params
		}
		let primary = rateLimitWindow(object["primary"])
		let secondary = rateLimitWindow(object["secondary"])
		let reachedType = object["rateLimitReachedType"] as? String
		guard primary != nil || secondary != nil || reachedType != nil else { return nil }
		return CodexRateLimitSnapshot(
			limitID: object["limitId"] as? String,
			primary: primary,
			secondary: secondary,
			reachedType: reachedType
		)
	}

	/// `CodexErrorInfo`: its string case, or the single key of an object case.
	public static func parseErrorInfo(_ value: Any?) -> String? {
		if let string = value as? String, !string.isEmpty { return string }
		if let object = value as? [String: Any], object.count == 1 { return object.keys.first }
		return nil
	}

	/// `turn.error` on `turn/completed`: its message and `codexErrorInfo`.
	public static func parseTurnError(from turn: [String: Any]) -> (message: String, errorInfo: String?)? {
		guard let error = turn["error"] as? [String: Any] else { return nil }
		let message = error["message"] as? String ?? ""
		return (message, parseErrorInfo(error["codexErrorInfo"]))
	}

	private static func rateLimitWindow(_ value: Any?) -> CodexRateLimitWindow? {
		guard let window = value as? [String: Any],
			let usedPercent = CodexJSONAccess.intValue(window["usedPercent"]) else { return nil }
		let minutes = CodexJSONAccess.intValue(window["windowDurationMins"])
		let resetsAt = CodexJSONAccess.int64Value(window["resetsAt"]).map { Date(timeIntervalSince1970: TimeInterval($0)) }
		return CodexRateLimitWindow(usedPercent: usedPercent, windowDurationMinutes: minutes, resetsAt: resetsAt)
	}
}
