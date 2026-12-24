import AgentRuntimeKit
import XCTest
@testable import CodexRuntimeKit

/// Which parts of a server request the approval and permissions parsers read.
final class CodexApprovalRequestFieldTests: XCTestCase {
	private let ids: [String: Any] = ["threadId": "thr-1", "turnId": "turn-1", "itemId": "item-1"]
	private let commandMethod = "item/commandExecution/requestApproval"
	private let genericMethod = "item/tool/requestApproval"

	private func approval(_ method: String, _ fields: [String: Any]) throws -> AgentApprovalRequest {
		try XCTUnwrap(CodexServerRequestParser.parseApprovalRequest(
			requestID: .int(1),
			method: method,
			params: ids.merging(fields) { _, new in new },
			activeThreadID: "thr-1",
			currentTurnID: "turn-1"
		))
	}

	private func permissions(_ fields: [String: Any]) -> AgentPermissionsRequest? {
		CodexServerRequestParser.parsePermissionsRequest(
			requestID: .int(1),
			method: "item/permissions/requestApproval",
			params: ids.merging(fields) { _, new in new },
			activeThreadID: "thr-1",
			currentTurnID: "turn-1"
		)
	}

	private func detail(_ label: String, in details: [AgentApprovalDetail]) -> String? {
		details.first { $0.label == label }?.value
	}

	private func decoded(_ json: String?) -> NSObject? {
		guard let data = json?.data(using: .utf8) else { return nil }
		return (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) as? NSObject
	}

	// MARK: - Ordinary requests

	func testCommandApprovalReadsItsFields() throws {
		let request = try approval(commandMethod, [
			"command": "swift test", "cwd": "/work", "reason": "Run tests", "grantRoot": "/work",
			"commandActions": [["type": "unknown", "command": "swift test"]],
			"proposedExecpolicyAmendment": ["swift", "test"]
		])
		XCTAssertEqual(request.kind, .commandExecution)
		XCTAssertEqual(request.command, "swift test")
		XCTAssertEqual(request.cwd, "/work")
		XCTAssertEqual(request.reason, "Run tests")
		XCTAssertEqual(request.grantRoot, "/work")
		XCTAssertEqual(decoded(request.proposedExecpolicyAmendmentJSON), ["swift", "test"] as NSArray)
		XCTAssertEqual(
			request.details.map(\.label),
			["Reason", "Command", "Working Directory", "Grant Root", "Command Actions", "Execpolicy Amendment"]
		)
		XCTAssertEqual(detail("Command", in: request.details), "swift test")
		XCTAssertEqual(
			decoded(detail("Command Actions", in: request.details)),
			[["type": "unknown", "command": "swift test"]] as NSArray
		)
	}

	func testCommandSpellingsAndArgumentLists() throws {
		let keys = [
			"command", "cmd", "rawCommand", "raw_command", "shellCommand", "shell_command", "argv", "args", "exec", "script",
			"Command", "raw-command"
		]
		for key in keys {
			XCTAssertEqual(try approval(commandMethod, [key: "ls"]).command, "ls", key)
			XCTAssertEqual(try approval(commandMethod, [key: ["ls", "-l"]]).command, "ls -l", key)
		}
		XCTAssertEqual(try approval("execCommandApproval", ["command": ["ls"], "cwd": "/work"]).command, "ls")
		XCTAssertEqual(try approval(commandMethod, ["command": "ls", "args": ["-l"]]).command, "ls")
	}

	func testKindFollowsMethodThenCommand() throws {
		XCTAssertEqual(try approval("item/fileChange/requestApproval", ["command": "ls"]).kind, .fileChange)
		XCTAssertEqual(try approval(genericMethod, ["command": "ls"]).kind, .commandExecution)
		XCTAssertEqual(try approval(genericMethod, [:]).kind, .fileChange)
		let patch = try approval("applyPatchApproval", ["fileChanges": ["/work/a": ["type": "add"]], "grantRoot": "/work"])
		XCTAssertEqual(patch.kind, .fileChange)
		XCTAssertNil(patch.command)
		XCTAssertEqual(patch.grantRoot, "/work")
	}

	func testApprovalFieldsInsideEnvelopes() throws {
		let fields: [String: Any] = ["command": "ls", "cwd": "/work", "reason": "List files"]
		var shapes = ["payload", "event", "request", "error", "msg", "item"].map { [$0: fields] as [String: Any] }
		shapes.append(["payload": ["msg": fields]])
		shapes.append(["request": ["item": fields]])
		for shape in shapes {
			let request = try approval(genericMethod, shape)
			XCTAssertEqual(request.kind, .commandExecution, "\(shape)")
			XCTAssertEqual(request.command, "ls", "\(shape)")
			XCTAssertEqual(request.cwd, "/work", "\(shape)")
			XCTAssertEqual(request.reason, "List files", "\(shape)")
		}
	}

	func testPermissionsRequestReadsItsFields() throws {
		let fields: [String: Any] = ["cwd": "/work", "reason": "Download", "permissions": ["network": ["enabled": true]]]
		for shape in [fields, ["payload": fields], ["request": fields]] {
			let request = try XCTUnwrap(permissions(shape))
			XCTAssertEqual(request.cwd, "/work")
			XCTAssertEqual(request.reason, "Download")
			XCTAssertEqual(request.permissionsObject as NSDictionary, ["network": ["enabled": true]])
			XCTAssertEqual(
				request.details.map(\.label),
				["Approval Type", "Working Directory", "Reason", "Requested Permissions"]
			)
		}
		XCTAssertNil(permissions(["cwd": "/work"]))
		XCTAssertNil(permissions(["cwd": "/work", "permissions": [String: Any]()]))
		XCTAssertNil(permissions(["permissions": ["network": ["enabled": true]]]))
	}

	// MARK: - Fields outside the request

	func testFieldsInOtherObjectsAreNotRead() throws {
		let other: [String: Any] = [
			"command": "other", "argv": ["other"], "cwd": "/other", "reason": "other", "grantRoot": "/other",
			"commandActions": ["other"], "proposedExecpolicyAmendment": ["other"]
		]
		for shape in [["metadata": other], ["item": ["arguments": other]], ["list": [other]]] as [[String: Any]] {
			let request = try approval(genericMethod, shape)
			XCTAssertEqual(request.kind, .fileChange, "\(shape)")
			XCTAssertNil(request.command, "\(shape)")
			XCTAssertNil(request.cwd, "\(shape)")
			XCTAssertNil(request.reason, "\(shape)")
			XCTAssertNil(request.grantRoot, "\(shape)")
			XCTAssertNil(request.proposedExecpolicyAmendmentJSON, "\(shape)")
			XCTAssertEqual(request.details.map(\.label), ["Method"], "\(shape)")
			// The kind is part of the ID, so it matches a request without the extra object.
			XCTAssertEqual(request.id, try approval(genericMethod, [:]).id, "\(shape)")
		}
	}

	func testArgumentListIsReadBeforeOtherObjects() throws {
		XCTAssertEqual(try approval(commandMethod, ["argv": ["ls"], "metadata": ["command": "other"]]).command, "ls")
	}

	func testCommandInUnexpectedShapeIsShownAsSent() throws {
		let shapes: [(Any, NSObject)] = [
			(["ls", 1] as [Any], ["ls", 1] as NSArray),
			(["program": "ls"], ["program": "ls"] as NSDictionary)
		]
		for (value, expected) in shapes {
			let request = try approval(commandMethod, [
				"command": value, "argv": ["other"], "payload": ["command": "other"], "metadata": ["command": "other"]
			])
			XCTAssertEqual(decoded(request.command), expected)
			XCTAssertEqual(detail("Command", in: request.details), request.command)
		}
	}

	func testMissingCommandListsCommandActionsOnly() throws {
		let actions = [["type": "read", "command": "cat a"]]
		for command in [nil, NSNull(), " "] as [Any?] {
			var fields: [String: Any] = ["commandActions": actions]
			fields["command"] = command
			let request = try approval(commandMethod, fields)
			XCTAssertNil(request.command)
			XCTAssertEqual(request.details.map(\.label), ["Command Actions"])
			XCTAssertEqual(decoded(detail("Command Actions", in: request.details)), actions as NSArray)
		}
	}

	func testPermissionsMustBeUsableInTheRequest() {
		let other: [String: Any] = ["permissions": ["network": ["enabled": true]], "cwd": "/other", "reason": "other"]
		XCTAssertNil(permissions(["cwd": "/work", "metadata": other]))
		XCTAssertNil(permissions(["permissions": ["network": ["enabled": true]], "metadata": other]))
		for value in [NSNull(), ["network"], "network", [String: Any]()] as [Any] {
			XCTAssertNil(permissions(["cwd": "/work", "permissions": value, "metadata": other]), "\(value)")
			XCTAssertNil(permissions(["cwd": "/work", "permissions": value, "payload": other]), "\(value)")
		}
		let request = permissions(["cwd": "/work", "permissions": ["network": ["enabled": true]], "metadata": other])
		XCTAssertNotNil(request)
		XCTAssertNil(request?.reason)
	}
}
