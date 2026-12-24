import XCTest
@testable import CodexRuntimeKit

/// Thread and turn IDs decide which notifications a host sees, so they must
/// come from the notification itself and never from a tool's arguments.
final class CodexNotificationIDLookupTests: XCTestCase {
	private func toolItem(_ arguments: [String: Any]) -> [String: Any] {
		["id": "call-1", "type": "mcpToolCall", "server": "example", "tool": "lookup", "arguments": arguments]
	}

	private func drops(_ params: [String: Any], current: String? = nil, active: Set<String> = ["turn-1"]) -> Bool {
		CodexNotificationInterpreter.routingDecision(
			method: "item/started",
			params: params,
			activeThreadID: "thr-1",
			currentTurnID: current,
			activeTurnIDs: active
		).shouldDrop
	}

	func testThreadIDInArgumentsDoesNotReplaceTheNotificationsOwn() {
		let item = toolItem(["threadId": "other", "conversationId": "other"])
		let own: [[String: Any]] = [
			["thread": ["id": "thr-1"]], ["thread": "thr-1"], ["turn": ["threadId": "thr-1"]], ["msg": ["threadId": "thr-1"]]
		]
		for envelope in own {
			let params = envelope.merging(["item": item, "turnId": "turn-1"]) { first, _ in first }
			XCTAssertEqual(CodexNotificationInterpreter.notificationThreadID(from: params), "thr-1", "\(envelope)")
			XCTAssertFalse(drops(params), "\(envelope)")
		}
	}

	func testTurnIDInArgumentsDoesNotReplaceTheNotificationsOwn() {
		let item = toolItem(["turnId": "old"])
		let own: [[String: Any]] = [["turn": ["id": "turn-1"]], ["turn": "turn-1"], ["msg": ["turn_id": "turn-1"]]]
		for envelope in own {
			let params = envelope.merging(["item": item, "threadId": "thr-1"]) { first, _ in first }
			XCTAssertEqual(CodexNotificationInterpreter.notificationTurnID(from: params), "turn-1", "\(envelope)")
			XCTAssertFalse(drops(params), "\(envelope)")
			XCTAssertFalse(drops(params, current: "turn-1", active: []), "\(envelope)")
		}
	}

	func testMissingIDsAreNotTakenFromArguments() {
		let params: [String: Any] = ["item": toolItem(["threadId": "other", "turnId": "old"])]
		XCTAssertNil(CodexNotificationInterpreter.notificationThreadID(from: params))
		XCTAssertNil(CodexNotificationInterpreter.notificationTurnID(from: params))
		XCTAssertFalse(drops(params), "nothing contradicts the active turn")

		// Matching IDs in the arguments don't make it belong to this session.
		let matching: [String: Any] = ["item": toolItem(["threadId": "thr-1", "turnId": "turn-1"])]
		XCTAssertTrue(drops(matching, active: []))
	}

	func testOtherThreadsAndInactiveTurnsAreStillDropped() {
		let item = toolItem(["threadId": "thr-1", "turnId": "turn-1"])
		XCTAssertTrue(drops(["threadId": "other", "item": item]))
		XCTAssertTrue(drops(["thread": ["id": "other"], "item": item]))
		XCTAssertTrue(drops(["threadId": "thr-1", "turnId": "old", "item": item]))
		XCTAssertTrue(drops(["threadId": "thr-1", "turn": ["id": "old"], "item": item]))
		XCTAssertTrue(drops(["threadId": "thr-1", "turn": ["id": "old"], "item": item], current: "turn-1", active: []))
	}

	func testEnvelopeShapesStillResolve() {
		let threads: [[String: Any]] = [
			["threadId": "t"], ["thread_id": "t"], ["threadID": "t"], ["conversationId": "t"], ["conversation_id": "t"],
			["thread": "t"], ["thread": ["id": "t"]], ["thread": ["threadId": "t"]], ["turn": ["threadId": "t"]],
			["item": ["threadId": "t"]]
		]
		let turns: [[String: Any]] = [
			["turnId": "t"], ["turn_id": "t"], ["turnID": "t"], ["turn": "t"], ["turn": ["id": "t"]], ["turn": ["turnId": "t"]],
			["item": ["turnId": "t"]]
		]
		func envelopes(_ body: [String: Any]) -> [[String: Any]] {
			[body, ["payload": ["msg": body]]] + ["payload", "event", "request", "error", "msg"].map { [$0: body] }
		}
		for params in threads.flatMap(envelopes) {
			XCTAssertEqual(CodexNotificationInterpreter.notificationThreadID(from: params), "t", "\(params)")
		}
		for params in turns.flatMap(envelopes) {
			XCTAssertEqual(CodexNotificationInterpreter.notificationTurnID(from: params), "t", "\(params)")
		}
		XCTAssertEqual(CodexNotificationInterpreter.notificationThreadID(from: ["threadId": 7]), "7")
		XCTAssertEqual(
			CodexNotificationInterpreter.notificationTurnID(from: ["id": "t", "msg": ["type": "task_started"]]), "t"
		)
	}
}
