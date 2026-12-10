import XCTest
@testable import CodexRuntimeKit

/// Phase 7b: a usage payload without a cached-input key is "not reported", which is not
/// the same as a reported 0. Codex also reports cache writes (`cacheWriteInputTokens`).
final class CodexTokenBreakdownCachedTests: XCTestCase {
	private func breakdown(_ usage: [String: Any]) throws -> CodexTokenBreakdown {
		let params: [String: Any] = ["turnId": "t-1", "tokenUsage": ["last": usage]]
		return try XCTUnwrap(CodexNotificationInterpreter.parseTurnTokenUsage(from: params)?.last)
	}

	func testCachedKeyAbsentIsNotReported() throws {
		let value = try breakdown(["inputTokens": 100, "outputTokens": 5])
		XCTAssertFalse(value.isCachedInputReported)
		XCTAssertEqual(value.cachedInputTokens, 0)
	}

	func testCachedZeroIsReported() throws {
		let value = try breakdown(["inputTokens": 100, "cachedInputTokens": 0, "outputTokens": 5])
		XCTAssertTrue(value.isCachedInputReported)
	}

	func testSnakeCaseCachedKeyIsReported() throws {
		let value = try breakdown(["input_tokens": 100, "cached_input_tokens": 40, "output_tokens": 5])
		XCTAssertTrue(value.isCachedInputReported)
		XCTAssertEqual(value.cachedInputTokens, 40)
	}

	func testCacheWriteIsParsedWhenPresent() throws {
		let value = try breakdown(["inputTokens": 100, "cachedInputTokens": 10, "cacheWriteInputTokens": 7, "outputTokens": 5])
		XCTAssertEqual(value.cacheWriteInputTokens, 7)
	}

	func testCacheWriteIsNilWhenAbsent() throws {
		let value = try breakdown(["inputTokens": 100, "outputTokens": 5])
		XCTAssertNil(value.cacheWriteInputTokens)
	}

	func testExistingInitializerMeansReported() {
		let value = CodexTokenBreakdown(inputTokens: 1, cachedInputTokens: 0, outputTokens: 1, reasoningOutputTokens: 0, totalTokens: 2)
		XCTAssertTrue(value.isCachedInputReported)
		XCTAssertNil(value.cacheWriteInputTokens)
	}
}
