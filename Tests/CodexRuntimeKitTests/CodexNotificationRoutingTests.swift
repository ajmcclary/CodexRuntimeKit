import XCTest
@testable import CodexRuntimeKit

/// Commands and file changes that carry an ID are exempt from the
/// inactive-turn check. These tests pin which notifications qualify.
final class CodexNotificationRoutingTests: XCTestCase {
	private typealias Notification = (method: String, body: [String: Any])

	/// Has no type of its own; only its arguments contain one.
	private func toolWithTypeInArguments(_ type: String) -> [String: Any] {
		["item": ["id": "call-1", "name": "lookup", "arguments": ["type": type]] as [String: Any]]
	}

	private let exempt: [Notification] = [
		// The method names the kind.
		("item/commandExecution/outputDelta", ["itemId": "item-1", "delta": "x"]),
		("item/fileChange/outputDelta", ["itemId": "fc-1", "delta": "x"]),
		// The item's own type names the kind.
		("item/started", ["item": ["id": "item-1", "type": "commandExecution"]]),
		("item/completed", ["item": ["id": "item-1", "type": "commandExecution"]]),
		("item/started", ["item": ["id": "fc-1", "type": "fileChange"]]),
		("item/completed", ["item": ["id": "fc-1", "type": "fileChange"]]),
		("item/started", ["item": ["id": "item-1", "type": "command_execution"]]),
		("item/started", ["item": ["id": "fc-1", "item_type": "file_change"]]),
		// The item's name does.
		("item/started", ["item": ["id": "item-1", "name": "local_shell"]]),
		// The item is inside an envelope, or its fields are on the envelope.
		("codex/event/item_started", ["msg": ["item": ["id": "item-1", "type": "commandExecution"]]]),
		("codex/event/item_completed", ["msg": ["itemId": "fc-1", "type": "fileChange"]]),
		("item/started", ["payload": ["item": ["id": "fc-1", "type": "fileChange"]]]),
		("item/started", ["event": ["item": ["id": "item-1", "type": "commandExecution"]]]),
		("item/started", ["request": ["item": ["id": "item-1", "type": "commandExecution"]]]),
		("item/started", ["payload": ["msg": ["item": ["id": "fc-1", "type": "fileChange"]]]]),
		("item/started", ["itemId": "item-1", "type": "commandExecution"])
	]

	private func drops(
		_ notification: Notification,
		turnID: String?,
		current: String? = nil,
		active: Set<String> = []
	) -> Bool {
		var params = notification.body
		if let turnID {
			params["threadId"] = "thr-1"
			params["turnId"] = turnID
		}
		return CodexNotificationInterpreter.routingDecision(
			method: notification.method,
			params: params,
			activeThreadID: "thr-1",
			currentTurnID: current,
			activeTurnIDs: active
		).shouldDrop
	}

	func testTypeInsideArgumentsDoesNotSkipTurnChecks() {
		for type in ["fileChange", "commandExecution"] {
			for method in ["item/started", "item/completed"] {
				let notification = (method, toolWithTypeInArguments(type))
				let label = "\(method) \(type)"
				XCTAssertTrue(drops(notification, turnID: "old", active: ["turn-1"]), label)
				XCTAssertTrue(drops(notification, turnID: "old", current: "turn-1"), label)
				XCTAssertTrue(drops(notification, turnID: nil), label)
			}
		}
	}

	func testToolWithTypeInsideArgumentsIsKeptForItsOwnTurn() {
		let notification = ("item/started", toolWithTypeInArguments("fileChange"))
		XCTAssertFalse(drops(notification, turnID: "turn-1", active: ["turn-1"]))
		XCTAssertFalse(drops(notification, turnID: "turn-1", current: "turn-1"))
		// Without a turn ID there is nothing to compare while a turn is active.
		XCTAssertFalse(drops(notification, turnID: nil, active: ["turn-1"]))
	}

	func testCommandsAndFileChangesWithIDsStayExempt() {
		for notification in exempt {
			let label = "\(notification.method) \(notification.body)"
			XCTAssertFalse(drops(notification, turnID: "turn-1", active: ["turn-1"]), label)
			XCTAssertFalse(drops(notification, turnID: "old", active: ["turn-1"]), label)
			XCTAssertFalse(drops(notification, turnID: "old", current: "turn-1"), label)
			XCTAssertFalse(drops(notification, turnID: nil), label)
			XCTAssertFalse(drops(notification, turnID: nil, active: ["turn-1"]), label)
		}
	}
}
