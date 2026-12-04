import Foundation

/// One Codex token-usage breakdown (`last` or `total` in `thread/tokenUsage/updated`).
/// Every count is 0 when absent, negative, or beyond `maxTokenCount`: an out-of-domain
/// value is dropped, never clamped, so it cannot fabricate a plausible total.
public struct CodexTokenBreakdown: Equatable, Sendable {
	public static let maxTokenCount = 1_000_000_000_000

	public let inputTokens: Int
	public let cachedInputTokens: Int
	public let outputTokens: Int
	public let reasoningOutputTokens: Int
	public let totalTokens: Int

	public init(inputTokens: Int, cachedInputTokens: Int, outputTokens: Int, reasoningOutputTokens: Int, totalTokens: Int) {
		self.inputTokens = Self.bounded(inputTokens)
		self.cachedInputTokens = Self.bounded(cachedInputTokens)
		self.outputTokens = Self.bounded(outputTokens)
		self.reasoningOutputTokens = Self.bounded(reasoningOutputTokens)
		self.totalTokens = Self.bounded(totalTokens)
	}

	static func bounded(_ raw: Int) -> Int {
		raw > 0 && raw <= maxTokenCount ? raw : 0
	}
}

/// A Codex token-usage update with the turn it belongs to (Phase 3). `last` is the
/// latest request's usage; `total` is the thread's running total.
public struct CodexTurnTokenUsage: Equatable, Sendable {
	public let turnID: String?
	public let last: CodexTokenBreakdown?
	public let total: CodexTokenBreakdown?
	public let modelContextWindow: Int?

	public init(turnID: String?, last: CodexTokenBreakdown?, total: CodexTokenBreakdown?, modelContextWindow: Int?) {
		self.turnID = turnID
		self.last = last
		self.total = total
		self.modelContextWindow = modelContextWindow
	}

	/// A copy carrying `turnID` when this update arrived without one.
	public func fillingTurnID(_ fallback: String?) -> CodexTurnTokenUsage {
		guard turnID == nil else { return self }
		return CodexTurnTokenUsage(turnID: fallback, last: last, total: total, modelContextWindow: modelContextWindow)
	}
}
