import XCTest
@testable import CodexRuntimeKit

/// A shell tool's name exempts it from the inactive-turn check, but only when
/// it is the tool's own name rather than something in its arguments.
final class CodexShellNameRoutingTests: XCTestCase {
	private typealias Notification = (method: String, body: [String: Any])

	private func tool(arguments: Any, name: String? = nil) -> [String: Any] {
		var item: [String: Any] = [
			"id": "call-1", "type": "mcpToolCall", "server": "example", "tool": "lookup", "arguments": arguments
		]
		item["name"] = name
		return ["item": item]
	}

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

	private func assertTurnChecked(_ body: [String: Any], _ label: String, line: UInt = #line) {
		for method in ["item/started", "item/completed"] {
			let notification = (method, body)
			XCTAssertTrue(drops(notification, turnID: "old", active: ["turn-1"]), label, line: line)
			XCTAssertTrue(drops(notification, turnID: "old", current: "turn-1"), label, line: line)
			XCTAssertTrue(drops(notification, turnID: nil), label, line: line)
			// Its own turn, or no turn ID while one is active: still delivered.
			XCTAssertFalse(drops(notification, turnID: "turn-1", active: ["turn-1"]), label, line: line)
			XCTAssertFalse(drops(notification, turnID: "turn-1", current: "turn-1"), label, line: line)
			XCTAssertFalse(drops(notification, turnID: nil, active: ["turn-1"]), label, line: line)
		}
	}

	func testShellNameInObjectArgumentsDoesNotSkipTurnChecks() {
		assertTurnChecked(tool(arguments: ["name": "shell"]), "name")
		assertTurnChecked(tool(arguments: ["toolName": "exec_command"]), "toolName")
		assertTurnChecked(tool(arguments: ["steps": [["name": "local_shell"]]]), "nested array")
	}

	func testShellNameInStringArgumentsDoesNotSkipTurnChecks() {
		assertTurnChecked(tool(arguments: #"{"name":"shell"}"#), "JSON string")
	}

	func testOwnNameWinsOverShellNameInArguments() {
		assertTurnChecked(tool(arguments: ["name": "shell"], name: "lookup"), "own name")
	}

	func testShellToolsAndCommandsStayExempt() {
		var exempt: [Notification] = [
			("item/commandExecution/outputDelta", ["itemId": "item-1", "delta": "x"]),
			("item/started", ["item": ["id": "item-1", "type": "commandExecution", "command": "ls"]]),
			("item/completed", ["item": ["id": "item-1", "type": "command_execution", "exitCode": 0]]),
			("item/completed", ["item": ["id": "fc-1", "type": "fileChange"]]),
			// Arguments don't affect a tool that is a shell itself.
			("item/started", ["item": ["id": "c", "name": "shell", "arguments": ["name": "lookup"]] as [String: Any]]),
			("item/started", ["item": ["id": "c", "type": "function_call", "name": "shell", "arguments": #"{"command":["ls"]}"#]]),
			// The item is inside an envelope, or its fields are on the envelope.
			("codex/event/item_started", ["msg": ["item": ["id": "c", "name": "shell"]]]),
			("codex/event/item_started", ["msg": ["call_id": "c", "name": "shell"]]),
			("item/started", ["payload": ["item": ["id": "c", "name": "shell"]]]),
			("item/started", ["event": ["item": ["id": "c", "name": "shell"]]]),
			("item/started", ["request": ["item": ["id": "c", "name": "shell"]]]),
			("item/started", ["payload": ["msg": ["item": ["id": "c", "name": "shell"]]]]),
			("item/started", ["itemId": "c", "name": "shell"])
		]
		for name in ["local_shell", "shell", "unified_exec", "exec_command", "run_shell_command", "functions.shell", "SHELL"] {
			exempt.append(("item/started", ["item": ["id": "c", "name": name]]))
		}
		for key in ["name", "toolName", "tool_name", "functionName", "function_name", "callName", "call_name"] {
			exempt.append(("item/completed", ["item": ["id": "c", key: "shell"]]))
		}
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
