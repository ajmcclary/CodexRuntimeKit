import CodexRuntimeKit
import XCTest

/// Runs the README's "Tool events" example, then contrasts it with incomplete
/// and unrecognized items. Imports the package without `@testable`, as a
/// consumer would.
final class CodexToolEventUsageTests: XCTestCase {
	private struct HostToolNames: CodexToolNamePolicy {
		let mcpServerName = "example"
		func hasExplicitServerPrefix(_ rawName: String) -> Bool { rawName.hasPrefix("mcp__example__") }
		func matchesServerIdentifier(_ rawValue: String?) -> Bool { rawValue == mcpServerName }
		func normalizeToolName(_ rawName: String) -> String {
			hasExplicitServerPrefix(rawName) ? String(rawName.dropFirst("mcp__example__".count)) : rawName
		}
	}

	private struct ToolResult {
		let name: String
		let invocationID: UUID?
		let argsJSON: String?
		let payload: [String: Any]
		let isError: Bool?
		let dedupKey: String
	}

	private let normalizer = CodexToolEventNormalizer(toolNamePolicy: HostToolNames())

	private func completed(
		_ item: [String: Any],
		file: StaticString = #filePath,
		line: UInt = #line
	) throws -> ToolResult {
		let event = normalizer.parseToolLifecycleEvent(method: "item/completed", params: ["item": item])
		guard case .result(let name, let invocationID, let argsJSON, let resultJSON, let isError, let dedupKey)? = event else {
			XCTFail("expected a result, got \(String(describing: event))", file: file, line: line)
			throw CancellationError()
		}
		return ToolResult(
			name: name,
			invocationID: invocationID,
			argsJSON: argsJSON,
			payload: try XCTUnwrap(CodexJSONAccess.object(from: resultJSON), file: file, line: line),
			isError: isError,
			dedupKey: dedupKey
		)
	}

	func testReadmeExampleNormalizesFailedCommand() throws {
		let method = "item/completed"
		let params: [String: Any] = [
			"threadId": "thr_1", "turnId": "turn_7",
			"item": [
				"id": "call_42", "type": "commandExecution", "command": "swift test",
				"status": "failed", "exitCode": 1, "aggregatedOutput": "1 test failed"
			]
		]
		let event = normalizer.parseToolLifecycleEvent(method: method, params: params)
		guard case .result(let name, let invocationID, let argsJSON, let resultJSON, let isError, let dedupKey)? = event else {
			return XCTFail("expected a result, got \(String(describing: event))")
		}
		XCTAssertEqual(name, "bash")
		XCTAssertEqual(isError, true)
		XCTAssertEqual(dedupKey, "call_42")
		XCTAssertNotNil(invocationID)
		XCTAssertEqual(invocationID, normalizer.invocationID(from: "call_42"))
		XCTAssertEqual(CodexJSONAccess.object(from: argsJSON)?["command"] as? String, "swift test")

		let payload = try XCTUnwrap(CodexJSONAccess.object(from: resultJSON))
		XCTAssertEqual(payload["status"] as? String, "failed")
		XCTAssertEqual(payload["exitCode"] as? Int, 1)
		XCTAssertEqual(payload["aggregatedOutput"] as? String, "1 test failed")

		XCTAssertTrue(normalizer.markToolEventEmitted(key: "result:\(dedupKey)"))
		XCTAssertFalse(normalizer.markToolEventEmitted(key: "result:\(dedupKey)"))
	}

	/// A call and its result share a key, so a host has to add the phase.
	func testCallAndResultShareDedupKeyAndInvocationID() throws {
		let item: [String: Any] = ["id": "call_42", "type": "commandExecution", "command": "ls", "status": "completed"]
		let started = normalizer.parseToolLifecycleEvent(method: "item/started", params: ["item": item])
		guard case .call(_, let callInvocationID, _, let callKey)? = started else {
			return XCTFail("expected a call, got \(String(describing: started))")
		}
		let result = try completed(item)
		XCTAssertEqual(result.dedupKey, callKey)
		XCTAssertEqual(result.invocationID, callInvocationID)
	}

	func testMissingAndWrongShapedOutputKeepTheRestOfTheCommand() throws {
		var item: [String: Any] = [
			"id": "call_1", "type": "commandExecution", "command": "ls", "status": "completed", "exitCode": 0
		]
		let missing = try completed(item)

		item["aggregatedOutput"] = ["not", "text"]
		let wrongShape = try completed(item)

		for result in [missing, wrongShape] {
			XCTAssertNil(result.payload["aggregatedOutput"])
			XCTAssertEqual(result.payload["command"] as? String, "ls")
			XCTAssertEqual(result.payload["exitCode"] as? Int, 0)
			XCTAssertEqual(result.isError, false)
			XCTAssertEqual(result.dedupKey, "call_1")
		}

		// A wrong-shaped field doesn't hide a usable alternative.
		item["stdout"] = "file.txt"
		XCTAssertEqual(try completed(item).payload["aggregatedOutput"] as? String, "file.txt")
	}

	func testUnknownKindWithoutNameFallsBackToLivenessWithItsIDs() throws {
		let method = "item/completed"
		let params: [String: Any] = [
			"threadId": "thr_1", "turnId": "turn_7",
			"item": ["id": "item_9", "type": "hologram"]
		]
		XCTAssertNil(normalizer.parseToolLifecycleEvent(method: method, params: params))

		let activity = try XCTUnwrap(CodexNotificationInterpreter.parseLivenessActivity(method: method, params: params))
		XCTAssertEqual(activity.kind, .unknownScoped)
		XCTAssertEqual(activity.method, method)
		XCTAssertEqual(activity.threadID, "thr_1")
		XCTAssertEqual(activity.turnID, "turn_7")
		XCTAssertEqual(activity.itemID, "item_9")
	}

	func testUnknownKindWithNameKeepsNameAndWholeItem() throws {
		let result = try completed([
			"id": "item_9", "type": "hologram", "name": "render_scene",
			"arguments": ["scene": "demo"], "frames": 12
		])
		XCTAssertEqual(result.name, "render_scene")
		XCTAssertNil(result.isError, "no exit code, flag or status reports an outcome")
		XCTAssertEqual(CodexJSONAccess.object(from: result.argsJSON)?["scene"] as? String, "demo")
		XCTAssertEqual(result.payload["type"] as? String, "hologram")
		XCTAssertEqual(result.payload["frames"] as? Int, 12)
	}
}
