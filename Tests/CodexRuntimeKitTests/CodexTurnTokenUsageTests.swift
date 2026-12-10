import XCTest
@testable import CodexRuntimeKit

/// Phase 3: `thread/tokenUsage/updated` keeps the turn it belongs to and the
/// input/output breakdown, so the app can save one usage row per Codex turn.
final class CodexTurnTokenUsageTests: XCTestCase {
	func testParsesTurnIDAndBreakdowns() throws {
		let params: [String: Any] = [
			"threadId": "th-1",
			"turnId": "t-9",
			"tokenUsage": [
				"last": ["inputTokens": 120, "cachedInputTokens": 20, "outputTokens": 30, "reasoningOutputTokens": 5, "totalTokens": 150],
				"total": ["inputTokens": 1120, "cachedInputTokens": 220, "outputTokens": 130, "reasoningOutputTokens": 15, "totalTokens": 1250],
				"modelContextWindow": 272_000,
			],
		]
		let usage = try XCTUnwrap(CodexNotificationInterpreter.parseTurnTokenUsage(from: params))
		XCTAssertEqual(usage.turnID, "t-9")
		XCTAssertEqual(usage.last, CodexTokenBreakdown(inputTokens: 120, cachedInputTokens: 20, outputTokens: 30, reasoningOutputTokens: 5, totalTokens: 150))
		XCTAssertEqual(usage.total, CodexTokenBreakdown(inputTokens: 1120, cachedInputTokens: 220, outputTokens: 130, reasoningOutputTokens: 15, totalTokens: 1250))
		XCTAssertEqual(usage.modelContextWindow, 272_000)
	}

	func testAcceptsSnakeCaseKeys() throws {
		let params: [String: Any] = [
			"turn_id": "t-2",
			"token_usage": [
				"last_token_usage": ["input_tokens": 7, "cached_input_tokens": 1, "output_tokens": 3, "reasoning_output_tokens": 2, "total_tokens": 10],
				"total_token_usage": ["input_tokens": 70, "output_tokens": 30, "total_tokens": 100],
				"model_context_window": 1000,
			],
		]
		let usage = try XCTUnwrap(CodexNotificationInterpreter.parseTurnTokenUsage(from: params))
		XCTAssertEqual(usage.turnID, "t-2")
		XCTAssertEqual(usage.last, CodexTokenBreakdown(inputTokens: 7, cachedInputTokens: 1, outputTokens: 3, reasoningOutputTokens: 2, totalTokens: 10))
		XCTAssertEqual(usage.total, CodexTokenBreakdown(inputTokens: 70, cachedInputTokens: 0, outputTokens: 30, reasoningOutputTokens: 0, totalTokens: 100, isCachedInputReported: false))
		XCTAssertEqual(usage.modelContextWindow, 1000)
	}

	func testMissingTurnIDStillParses() throws {
		let params: [String: Any] = ["tokenUsage": ["total": ["inputTokens": 5, "outputTokens": 1, "totalTokens": 6]]]
		let usage = try XCTUnwrap(CodexNotificationInterpreter.parseTurnTokenUsage(from: params))
		XCTAssertNil(usage.turnID)
		XCTAssertNil(usage.last)
		XCTAssertEqual(usage.total?.totalTokens, 6)
	}

	func testNoUsageReturnsNil() {
		XCTAssertNil(CodexNotificationInterpreter.parseTurnTokenUsage(from: ["turnId": "t-1"]))
		XCTAssertNil(CodexNotificationInterpreter.parseTurnTokenUsage(from: ["turnId": "t-1", "tokenUsage": [String: Any]()]))
	}

	func testNegativeOrOutOfDomainCountsBecomeZero() throws {
		let params: [String: Any] = [
			"turnId": "t-1",
			"tokenUsage": ["total": ["inputTokens": -1, "outputTokens": 2_000_000_000_000, "totalTokens": 9]],
		]
		let total = try XCTUnwrap(CodexNotificationInterpreter.parseTurnTokenUsage(from: params)?.total)
		XCTAssertEqual(total.inputTokens, 0)
		XCTAssertEqual(total.outputTokens, 0)
		XCTAssertEqual(total.totalTokens, 9)
		XCTAssertEqual(CodexTokenBreakdown.maxTokenCount, 1_000_000_000_000)
	}

	func testExistingTokenUsageParseIsUnchanged() throws {
		let params: [String: Any] = ["turnId": "t-1", "tokenUsage": ["last": ["totalTokens": 150], "total": ["totalTokens": 1250], "modelContextWindow": 9]]
		let usage = try XCTUnwrap(CodexNotificationInterpreter.parseTokenUsagePayload(from: params))
		XCTAssertEqual(usage.lastTotalTokens, 150)
		XCTAssertEqual(usage.totalTotalTokens, 1250)
		XCTAssertEqual(usage.modelContextWindow, 9)
	}
}
