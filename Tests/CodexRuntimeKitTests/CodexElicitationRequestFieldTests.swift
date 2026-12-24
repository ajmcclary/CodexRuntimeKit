import AgentRuntimeKit
import XCTest
@testable import CodexRuntimeKit

/// Which parts of a server request the elicitation parser reads.
final class CodexElicitationRequestFieldTests: XCTestCase {
	private let schema: [String: Any] = ["type": "object", "properties": ["name": ["type": "string"]]]

	private func elicitation(
		_ params: [String: Any],
		activeThreadID: String? = "active-thread",
		currentTurnID: String? = "current-turn"
	) throws -> AgentMCPElicitationRequest {
		try XCTUnwrap(CodexServerRequestParser.parseMCPElicitationRequest(
			requestID: .int(1),
			method: "mcpServer/elicitation/request",
			params: params,
			activeThreadID: activeThreadID,
			currentTurnID: currentTurnID
		))
	}

	private func detail(_ label: String, in request: AgentMCPElicitationRequest) -> String? {
		request.details.first { $0.label == label }?.value
	}

	private func decoded(_ json: String?) -> NSDictionary? {
		CodexJSONAccess.object(from: json).map { $0 as NSDictionary }
	}

	// MARK: - Ordinary requests

	func testElicitationReadsItsFields() throws {
		let request = try elicitation([
			"threadId": "thr-1", "turnId": "turn-1", "itemId": "item-1",
			"serverName": "example", "toolName": "lookup", "title": "Choose a name",
			"message": "Which name?", "requestedSchema": schema, "defaultContent": ["name": "a"]
		])
		XCTAssertEqual(request.threadID, "thr-1")
		XCTAssertEqual(request.turnID, "turn-1")
		XCTAssertEqual(request.itemID, "item-1")
		XCTAssertEqual(request.serverName, "example")
		XCTAssertEqual(request.toolName, "lookup")
		XCTAssertEqual(request.title, "Choose a name")
		XCTAssertNil(request.prompt)
		XCTAssertEqual(request.message, "Which name?")
		XCTAssertEqual(decoded(request.schemaJSON), schema as NSDictionary)
		XCTAssertEqual(decoded(request.defaultContentJSON), ["name": "a"])
		XCTAssertEqual(
			request.details.map(\.label),
			["Server", "Tool", "Prompt", "Schema", "Default Content", "Raw Request"]
		)
		XCTAssertEqual(detail("Prompt", in: request), "Which name?")
	}

	func testPromptAndMessageAreKeptApart() throws {
		for key in ["prompt", "reason", "description"] {
			let request = try elicitation(["message": "Which name?", key: "Setup"])
			XCTAssertEqual(request.prompt, "Setup", key)
			XCTAssertEqual(request.message, "Which name?", key)
			XCTAssertEqual(detail("Prompt", in: request), "Setup", key)
		}
	}

	func testAlternateSpellings() throws {
		for key in ["server", "serverName", "server_name", "mcpServer", "mcp_server", "mcpServerName", "mcp_server_name"] {
			XCTAssertEqual(try elicitation([key: "example"]).serverName, "example", key)
		}
		for key in ["tool", "toolName", "tool_name", "name"] {
			XCTAssertEqual(try elicitation([key: "lookup"]).toolName, "lookup", key)
		}
		for key in ["schema", "contentSchema", "content_schema", "requestedSchema", "requested_schema"] {
			XCTAssertEqual(decoded(try elicitation([key: schema]).schemaJSON), schema as NSDictionary, key)
		}
		for key in ["defaultContent", "default_content", "content"] {
			XCTAssertEqual(decoded(try elicitation([key: ["name": "a"]]).defaultContentJSON), ["name": "a"], key)
		}
	}

	func testElicitationFieldsInsideEnvelopes() throws {
		let fields: [String: Any] = [
			"threadId": "thr-1", "turnId": "turn-1", "itemId": "item-1",
			"serverName": "example", "title": "Choose a name", "message": "Which name?", "requestedSchema": schema
		]
		var shapes = ["payload", "event", "request", "error", "msg"].map { [$0: fields] as [String: Any] }
		shapes.append(["payload": ["msg": fields]])
		for shape in shapes {
			let request = try elicitation(shape)
			XCTAssertEqual(request.threadID, "thr-1", "\(shape)")
			XCTAssertEqual(request.turnID, "turn-1", "\(shape)")
			XCTAssertEqual(request.itemID, "item-1", "\(shape)")
			XCTAssertEqual(request.serverName, "example", "\(shape)")
			XCTAssertEqual(request.title, "Choose a name", "\(shape)")
			XCTAssertEqual(request.message, "Which name?", "\(shape)")
			XCTAssertEqual(decoded(request.schemaJSON), schema as NSDictionary, "\(shape)")
		}
	}

	func testMissingFieldsUseDefaults() throws {
		let request = try elicitation(["mode": "form"])
		XCTAssertEqual(request.threadID, "active-thread")
		XCTAssertEqual(request.turnID, "current-turn")
		XCTAssertEqual(request.title, "MCP Elicitation Requested")
		XCTAssertEqual(request.details.map(\.label), ["Raw Request"])

		let detached = try elicitation(["mode": "form"], activeThreadID: nil, currentTurnID: nil)
		XCTAssertTrue(detached.threadID.hasPrefix("thread:"))
		XCTAssertTrue(detached.turnID.hasPrefix("turn:"))
		XCTAssertTrue(detached.itemID.hasPrefix("item:"))
	}

	// MARK: - Fields outside the request

	func testSchemaTextIsNotReadAsRequestText() throws {
		let request = try elicitation([
			"serverName": "example", "message": "Which name?",
			"requestedSchema": [
				"type": "object",
				"properties": ["name": ["type": "string", "title": "Name", "description": "Full name"]]
			]
		])
		XCTAssertNil(request.prompt)
		XCTAssertNil(request.toolName)
		XCTAssertEqual(request.title, "MCP Elicitation Requested")
		XCTAssertEqual(request.message, "Which name?")
		XCTAssertEqual(detail("Prompt", in: request), "Which name?")
	}

	func testFieldsInOtherObjectsAreNotRead() throws {
		let other: [String: Any] = [
			"title": "other", "prompt": "other", "message": "other", "server": "other", "tool": "other",
			"schema": ["type": "other"], "content": ["name": "other"], "thread": "other", "turn": "other", "item": "other"
		]
		for shape in [["_meta": other], ["metadata": other], ["list": [other]]] as [[String: Any]] {
			let request = try elicitation(shape)
			XCTAssertEqual(request.threadID, "active-thread", "\(shape)")
			XCTAssertEqual(request.turnID, "current-turn", "\(shape)")
			XCTAssertTrue(request.itemID.hasPrefix("item:"), "\(shape)")
			XCTAssertEqual(request.title, "MCP Elicitation Requested", "\(shape)")
			XCTAssertNil(request.prompt, "\(shape)")
			XCTAssertNil(request.message, "\(shape)")
			XCTAssertNil(request.serverName, "\(shape)")
			XCTAssertNil(request.toolName, "\(shape)")
			XCTAssertNil(request.schemaJSON, "\(shape)")
			XCTAssertNil(request.defaultContentJSON, "\(shape)")
			XCTAssertEqual(request.details.map(\.label), ["Raw Request"], "\(shape)")
		}
	}
}
