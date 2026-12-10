import Foundation
import XCTest
@testable import CodexRuntimeKit

/// Phase 7d: `account/rateLimits/updated` and the `account/rateLimits/read`
/// response carry a `RateLimitSnapshot`; turn errors carry `codexErrorInfo`.
final class CodexRateLimitSnapshotTests: XCTestCase {
	func testParsesBothWindows() throws {
		let params: [String: Any] = ["rateLimits": [
			"limitId": "codex",
			"primary": ["usedPercent": 42, "windowDurationMins": 300, "resetsAt": 1_796_940_000],
			"secondary": ["usedPercent": 7, "windowDurationMins": 10_080, "resetsAt": 1_797_400_000],
		]]
		let snapshot = try XCTUnwrap(CodexNotificationInterpreter.parseRateLimitSnapshot(from: params))
		XCTAssertEqual(snapshot.limitID, "codex")
		XCTAssertEqual(snapshot.primary, CodexRateLimitWindow(usedPercent: 42, windowDurationMinutes: 300, resetsAt: Date(timeIntervalSince1970: 1_796_940_000)))
		XCTAssertEqual(snapshot.secondary, CodexRateLimitWindow(usedPercent: 7, windowDurationMinutes: 10_080, resetsAt: Date(timeIntervalSince1970: 1_797_400_000)))
		XCTAssertNil(snapshot.reachedType)
	}

	func testNullsStayNil() throws {
		let params: [String: Any] = ["rateLimits": [
			"primary": ["usedPercent": 100, "windowDurationMins": NSNull(), "resetsAt": NSNull()],
			"secondary": NSNull(),
		]]
		let snapshot = try XCTUnwrap(CodexNotificationInterpreter.parseRateLimitSnapshot(from: params))
		XCTAssertEqual(snapshot.primary, CodexRateLimitWindow(usedPercent: 100, windowDurationMinutes: nil, resetsAt: nil))
		XCTAssertNil(snapshot.secondary)
	}

	func testReachedTypeIsKept() throws {
		let params: [String: Any] = ["rateLimits": [
			"primary": ["usedPercent": 100],
			"rateLimitReachedType": "rate_limit_reached",
		]]
		XCTAssertEqual(CodexNotificationInterpreter.parseRateLimitSnapshot(from: params)?.reachedType, "rate_limit_reached")
	}

	func testBareSnapshotParses() throws {
		let bare: [String: Any] = ["limitId": "codex", "primary": ["usedPercent": 1, "windowDurationMins": 10_080]]
		XCTAssertEqual(CodexNotificationInterpreter.parseRateLimitSnapshot(from: bare)?.primary?.usedPercent, 1)
	}

	func testMalformedIsNil() {
		XCTAssertNil(CodexNotificationInterpreter.parseRateLimitSnapshot(from: [:]))
		XCTAssertNil(CodexNotificationInterpreter.parseRateLimitSnapshot(from: ["rateLimits": 5]))
		let noPercent: [String: Any] = ["rateLimits": ["primary": ["windowDurationMins": 300]]]
		XCTAssertNil(CodexNotificationInterpreter.parseRateLimitSnapshot(from: noPercent))
		let onePercent: [String: Any] = ["rateLimits": [
			"primary": ["windowDurationMins": 300],
			"secondary": ["usedPercent": 3],
		]]
		let snapshot = CodexNotificationInterpreter.parseRateLimitSnapshot(from: onePercent)
		XCTAssertNil(snapshot?.primary)
		XCTAssertEqual(snapshot?.secondary?.usedPercent, 3)
	}

	func testErrorInfoForms() {
		XCTAssertEqual(CodexNotificationInterpreter.parseErrorInfo("usageLimitExceeded"), "usageLimitExceeded")
		XCTAssertEqual(CodexNotificationInterpreter.parseErrorInfo(["httpConnectionFailed": ["httpStatusCode": 429]]), "httpConnectionFailed")
		XCTAssertNil(CodexNotificationInterpreter.parseErrorInfo(nil))
		XCTAssertNil(CodexNotificationInterpreter.parseErrorInfo(NSNull()))
	}

	func testErrorNotificationCarriesErrorInfo() throws {
		let params: [String: Any] = [
			"error": ["message": "You've hit your usage limit", "codexErrorInfo": "usageLimitExceeded"],
			"willRetry": false, "threadId": "t", "turnId": "u",
		]
		let notification = try XCTUnwrap(CodexNotificationInterpreter.parseErrorNotification(from: params))
		XCTAssertEqual(notification.errorInfo, "usageLimitExceeded")
		XCTAssertEqual(notification.turnID, "u")
	}

	func testTurnErrorIsParsed() throws {
		let turn: [String: Any] = ["id": "u", "status": "failed", "error": ["message": "m", "codexErrorInfo": "usageLimitExceeded"]]
		let parsed = try XCTUnwrap(CodexNotificationInterpreter.parseTurnError(from: turn))
		XCTAssertEqual(parsed.message, "m")
		XCTAssertEqual(parsed.errorInfo, "usageLimitExceeded")
		XCTAssertNil(CodexNotificationInterpreter.parseTurnError(from: ["id": "u", "status": "completed"]))
	}

	func testRateLimitsEventCase() {
		let event = CodexRuntimeEvent.rateLimits(CodexRateLimitSnapshot(limitID: nil, primary: nil, secondary: nil, reachedType: nil))
		guard case .rateLimits = event else { return XCTFail("wrong case") }
	}
}
