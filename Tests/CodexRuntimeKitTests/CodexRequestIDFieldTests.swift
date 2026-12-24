import AgentRuntimeKit
import XCTest
@testable import CodexRuntimeKit

/// Which parts of a notification or request supply its item ID and thread.
final class CodexRequestIDFieldTests: XCTestCase {
	private let approvalMethod = "item/commandExecution/requestApproval"

	private func approval(_ params: [String: Any], activeThreadID: String? = "thr-1") -> AgentApprovalRequest? {
		CodexServerRequestParser.parseApprovalRequest(
			requestID: .int(1), method: approvalMethod, params: params,
			activeThreadID: activeThreadID, currentTurnID: "turn-1"
		)
	}

	private func permissions(_ params: [String: Any], activeThreadID: String? = "thr-1") -> AgentPermissionsRequest? {
		let fields: [String: Any] = ["cwd": "/work", "permissions": ["network": ["enabled": true]]]
		return CodexServerRequestParser.parsePermissionsRequest(
			requestID: .int(1), method: "item/permissions/requestApproval",
			params: fields.merging(params) { _, new in new },
			activeThreadID: activeThreadID, currentTurnID: "turn-1"
		)
	}

	private func userInput(_ params: [String: Any], activeThreadID: String? = "thr-1") -> AgentRequestUserInputRequest? {
		let fields: [String: Any] = ["questions": [["id": "q-1", "header": "Name", "question": "Which name?"]]]
		return CodexServerRequestParser.parseRequestUserInputRequest(
			requestID: .int(1), method: "item/tool/requestUserInput",
			params: fields.merging(params) { _, new in new },
			activeThreadID: activeThreadID, currentTurnID: "turn-1"
		)
	}

	private func elicitation(_ params: [String: Any]) -> AgentMCPElicitationRequest? {
		CodexServerRequestParser.parseMCPElicitationRequest(
			requestID: .int(1), method: "mcpServer/elicitation/request", params: params,
			activeThreadID: "thr-1", currentTurnID: "turn-1"
		)
	}

	/// The thread each parser that checks threads settles on, or `nil` if it rejects the request.
	private func threads(_ params: [String: Any], activeThreadID: String?) -> [String?] {
		let params = params.merging(["itemId": "item-1"]) { own, _ in own }
		return [
			approval(params, activeThreadID: activeThreadID)?.threadID,
			permissions(params, activeThreadID: activeThreadID)?.threadID,
			userInput(params, activeThreadID: activeThreadID)?.threadID
		]
	}

	// MARK: - Ordinary shapes

	func testItemIDFromBodyItemAndEnvelopes() {
		let keys = ["itemId", "item_id", "itemID", "callId", "call_id", "invocationId", "invocation_id"]
		var bodies: [[String: Any]] = keys.map { [$0: "item-1"] }
		bodies += (["id"] + keys).map { ["item": [$0: "item-1"]] }
		bodies += [["item": "item-1"]]
		for body in bodies {
			var shapes = ["payload", "event", "request", "error", "msg"].map { [$0: body] as [String: Any] }
			shapes += [body, ["payload": ["msg": body]]]
			for shape in shapes {
				let label = "\(shape)"
				XCTAssertEqual(CodexNotificationInterpreter.notificationItemID(from: shape), "item-1", label)
				XCTAssertEqual(approval(shape)?.itemID, "item-1", label)
				XCTAssertEqual(permissions(shape)?.itemID, "item-1", label)
				XCTAssertEqual(userInput(shape)?.itemID, "item-1", label)
				XCTAssertEqual(elicitation(shape)?.itemID, "item-1", label)
			}
		}
	}

	func testItemIDPrecedenceAndNumbers() {
		func itemID(_ params: [String: Any]) -> String? { CodexNotificationInterpreter.notificationItemID(from: params) }
		XCTAssertEqual(itemID(["item": ["id": "inner"], "itemId": "outer"]), "inner")
		XCTAssertEqual(itemID(["itemId": "body", "payload": ["itemId": "envelope"]]), "body")
		XCTAssertEqual(itemID(["id": "last", "itemId": "item-1"]), "item-1")
		XCTAssertEqual(itemID(["id": "last"]), "last")
		XCTAssertEqual(itemID(["itemId": 7]), "7")
	}

	func testMissingItemID() {
		XCTAssertNil(CodexNotificationInterpreter.notificationItemID(from: ["threadId": "thr-1"]))
		XCTAssertEqual(approval(["threadId": "thr-1"])?.itemID.hasPrefix("item:"), true)
		XCTAssertEqual(elicitation(["threadId": "thr-1"])?.itemID.hasPrefix("item:"), true)
		XCTAssertNil(permissions(["threadId": "thr-1"]))
		XCTAssertNil(userInput(["threadId": "thr-1"]))
	}

	func testThreadFromBodyAndEnvelopes() {
		for thread in ["thr-1", ["id": "thr-1"]] as [Any] {
			let body: [String: Any] = ["thread": thread]
			var shapes = ["payload", "event", "request", "error", "msg"].map { [$0: body] as [String: Any] }
			shapes += [body, ["payload": ["msg": body]]]
			for shape in shapes {
				XCTAssertEqual(threads(shape, activeThreadID: "thr-1"), ["thr-1", "thr-1", "thr-1"], "\(shape)")
				XCTAssertEqual(threads(shape, activeThreadID: nil), ["thr-1", "thr-1", "thr-1"], "\(shape)")
				XCTAssertEqual(threads(shape, activeThreadID: "thr-2"), [nil, nil, nil], "\(shape)")
			}
		}
		XCTAssertEqual(threads(["threadId": "thr-1"], activeThreadID: "thr-2"), [nil, nil, nil])
		XCTAssertEqual(threads([:], activeThreadID: "thr-1"), ["thr-1", "thr-1", "thr-1"])
	}

	// MARK: - Values in other objects

	func testItemIDInOtherObjectsIsNotRead() {
		for shape in [["metadata": ["itemId": "other"]], ["list": [["callId": "other"]]]] as [[String: Any]] {
			XCTAssertNil(CodexNotificationInterpreter.notificationItemID(from: shape), "\(shape)")
			XCTAssertEqual(approval(shape)?.itemID, approval([:])?.itemID, "\(shape)")
			XCTAssertEqual(approval(shape)?.id, approval([:])?.id, "\(shape)")
			XCTAssertNil(permissions(shape), "\(shape)")
			XCTAssertNil(userInput(shape), "\(shape)")
		}
		let item: [String: Any] = ["type": "mcpToolCall", "arguments": ["id": "other", "itemId": "other"]]
		XCTAssertNil(CodexNotificationInterpreter.notificationItemID(from: ["item": item]))
		let beside: [String: Any] = ["item": item, "itemId": "item-1"]
		XCTAssertEqual(CodexNotificationInterpreter.notificationItemID(from: beside), "item-1")
		XCTAssertEqual(elicitation(beside)?.itemID, "item-1")
	}

	func testLivenessUsesTheNotificationsItemID() {
		let item: [String: Any] = ["type": "mcpToolCall", "arguments": ["itemId": "other"]]
		let scoped = CodexNotificationInterpreter.parseLivenessActivity(
			method: "item/started", params: ["turnId": "turn-1", "item": item]
		)
		XCTAssertEqual(scoped?.kind, .unknownScoped)
		XCTAssertNil(scoped?.itemID)
		XCTAssertNil(CodexNotificationInterpreter.parseLivenessActivity(method: "item/started", params: ["item": item]))
	}

	func testThreadInOtherObjectsIsNotRead() {
		for shape in [["metadata": ["thread": "other"]], ["list": [["thread": "other"]]]] as [[String: Any]] {
			XCTAssertEqual(threads(shape, activeThreadID: "thr-1"), ["thr-1", "thr-1", "thr-1"], "\(shape)")
			XCTAssertEqual(threads(shape, activeThreadID: nil), [nil, nil, nil], "\(shape)")
		}
	}
}
