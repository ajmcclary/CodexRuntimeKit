import Synchronization
import XCTest
@testable import CodexRuntimeKit

/// Characterization of the parser surface moved from the controller's
/// ToolEvents extension. Payload shapes mirror the app-side shim suites
/// (CodexNativeSessionControllerCommandExecutionTests /
/// InboundEventCoverageTests), which continue to gate the same behavior
/// through the controller forwarders.
final class CodexToolEventParsingTests: XCTestCase {
	private struct PolicyStub: CodexToolNamePolicy {
		var mcpServerName: String { "RepoPrompt" }
		func hasExplicitServerPrefix(_ rawName: String) -> Bool {
			rawName.lowercased().hasPrefix("mcp__repoprompt__")
		}
		func matchesServerIdentifier(_ rawValue: String?) -> Bool {
			rawValue?.lowercased() == "repoprompt"
		}
		func normalizeToolName(_ rawName: String) -> String {
			rawName.lowercased()
		}
	}

	private func makeNormalizer() -> CodexToolEventNormalizer {
		CodexToolEventNormalizer(toolNamePolicy: PolicyStub())
	}

	func testCommandExecutionItemLifecycleParsesCallAndResult() {
		let normalizer = makeNormalizer()
		let started: [String: Any] = [
			"item": [
				"id": "item-1",
				"type": "commandExecution",
				"command": "ls -la",
				"status": "inProgress"
			]
		]
		guard case .call(let name, _, _, _)? = normalizer.parseToolLifecycleEvent(method: "item/started", params: started) else {
			return XCTFail("expected call event")
		}
		XCTAssertEqual(name, "bash")

		let completed: [String: Any] = [
			"item": [
				"id": "item-1",
				"type": "commandExecution",
				"command": "ls -la",
				"status": "completed",
				"exitCode": 0,
				"aggregatedOutput": "file.txt"
			]
		]
		guard case .result(let rname, _, _, let resultJSON, let isError, _)? = normalizer.parseToolLifecycleEvent(method: "item/completed", params: completed) else {
			return XCTFail("expected result event")
		}
		XCTAssertEqual(rname, "bash")
		XCTAssertEqual(isError, false)
		XCTAssertTrue(resultJSON.contains(#""status":"completed""#))
	}

	func testRepoPromptToolNameNormalizesThroughPolicy() {
		let normalizer = makeNormalizer()
		let candidate: [String: Any] = [
			"name": "mcp__RepoPrompt__ApplyEdits",
			"type": "mcpToolCall"
		]
		XCTAssertEqual(
			normalizer.normalizedToolName(from: candidate),
			"mcp__RepoPrompt__mcp__repoprompt__applyedits"
		)
	}

	func testFileChangeTypeInsideArgumentsDoesNotReclassifyTool() throws {
		let normalizer = makeNormalizer()
		let item: [String: Any] = [
			"id": "call-1",
			"name": "lookup",
			"arguments": ["type": "fileChange"]
		]
		let started = normalizer.parseToolLifecycleEvent(method: "item/started", params: ["item": item])
		guard case .call(let name, _, let argsJSON, _)? = started else {
			return XCTFail("expected call event")
		}
		XCTAssertEqual(name, "lookup")
		XCTAssertEqual(CodexJSONAccess.object(from: argsJSON)?["type"] as? String, "fileChange")

		let completed = normalizer.parseToolLifecycleEvent(method: "item/completed", params: ["item": item])
		guard case .result(let resultName, _, _, _, _, _)? = completed else {
			return XCTFail("expected result event")
		}
		XCTAssertEqual(resultName, "lookup")
		XCTAssertFalse(normalizer.isFileChangeTerminal("call-1"))
	}

	func testFileChangeTypeOnItemStillParsesAsApplyPatch() {
		for typeKey in ["type", "itemType", "item_type"] {
			let event = makeNormalizer().parseToolLifecycleEvent(
				method: "item/started",
				params: ["item": ["id": "fc-1", typeKey: "fileChange"]]
			)
			guard case .call(let name, _, _, _)? = event else {
				return XCTFail("expected call event for \(typeKey)")
			}
			XCTAssertEqual(name, "apply_patch")
		}
	}

	func testFileChangeOutputDeltaSuppressedAfterTerminal() {
		let normalizer = makeNormalizer()
		let deltaParams: [String: Any] = [
			"msg": ["itemId": "fc-1", "delta": "patching...\n"]
		]
		XCTAssertNotNil(normalizer.parseFileChangeOutputDeltaEvent(params: deltaParams))
		normalizer.fileChangeStreamCompleted(itemID: "fc-1")
		XCTAssertNil(normalizer.parseFileChangeOutputDeltaEvent(params: deltaParams))
	}

	func testExecCommandBeginAndEndEventsParse() {
		let normalizer = makeNormalizer()
		let begin: [String: Any] = [
			"msg": [
				"type": "exec_command_begin",
				"call_id": "call-9",
				"command": ["bash", "-lc", "sleep 1"]
			]
		]
		let beginEvent = normalizer.parseExecCommandBeginEvent(params: begin)
		XCTAssertNotNil(beginEvent)
		XCTAssertEqual(beginEvent?.dedupKey, "call-9")

		let end: [String: Any] = [
			"msg": [
				"type": "exec_command_end",
				"call_id": "call-9",
				"exit_code": 0,
				"stdout": "done"
			]
		]
		let endEvent = normalizer.parseExecCommandEndEvent(params: end)
		XCTAssertNotNil(endEvent)
		XCTAssertEqual(endEvent?.dedupKey, "call-9")
	}

	func testPositiveExitCodeOverridesSuccessStatus() {
		let normalizer = makeNormalizer()
		let item: [String: Any] = [
			"id": "item-1", "type": "commandExecution", "status": "completed", "exitCode": 1
		]
		guard case .result(_, _, _, _, let isError, _)? = normalizer.parseToolLifecycleEvent(
			method: "item/completed", params: ["item": item]
		) else {
			return XCTFail("expected result event")
		}
		XCTAssertEqual(isError, true)
		XCTAssertEqual(isError, normalizer.toolIsError(from: item))

		let end = normalizer.parseExecCommandEndEvent(params: [
			"msg": ["call_id": "call-1", "status": "completed", "exit_code": 1]
		])
		XCTAssertEqual(end?.isError, true)
	}

	func testSuccessStatusWithoutPositiveExitCodeIsNotAnError() {
		// Command wrappers can report -1 even when the command succeeded.
		for exitCode in [nil, 0, -1] {
			XCTAssertEqual(
				CodexToolEventNormalizer.commandExecutionEndIsError(exitCode: exitCode, status: "completed"),
				false
			)
		}
	}

	func testExecCommandEndEventSaturatesHugeDurationInsteadOfOverflowing() {
		let normalizer = makeNormalizer()
		let end: [String: Any] = [
			"msg": [
				"type": "exec_command_end",
				"call_id": "call-10",
				"exit_code": 0,
				"duration": ["secs": 9_223_372_036_854_776, "nanos": 0]
			]
		]
		let endEvent = normalizer.parseExecCommandEndEvent(params: end)
		XCTAssertNotNil(endEvent)
		let result = endEvent.flatMap { CodexJSONAccess.object(from: $0.resultJSON) }
		XCTAssertEqual(result?["durationMs"] as? Int, Int.max)
	}

	func testRunningStatusDoesNotTreatEmptyObjectAsOutput() throws {
		let empty = CodexToolEventNormalizer.withCommandExecutionRunningStatus(
			raw: " {} ", processID: nil, appendOutput: nil
		)
		let emptyObject = try XCTUnwrap(CodexJSONAccess.object(from: empty))
		XCTAssertNil(emptyObject["aggregatedOutput"])
		XCTAssertEqual(emptyObject["status"] as? String, "running")

		let appended = CodexToolEventNormalizer.withCommandExecutionRunningStatus(
			raw: "{}", processID: nil, appendOutput: "building"
		)
		XCTAssertEqual(CodexToolEventNormalizer.commandExecutionOutputText(from: appended), "building")

		// Text that isn't a JSON object is still kept as output.
		let text = CodexToolEventNormalizer.withCommandExecutionRunningStatus(
			raw: "building", processID: nil, appendOutput: nil
		)
		XCTAssertEqual(CodexToolEventNormalizer.commandExecutionOutputText(from: text), "building")
	}

	func testInvocationIDIsDeterministicForNonUUIDItemIDs() {
		let normalizer = makeNormalizer()
		let a = normalizer.invocationID(from: "call_abc123")
		let b = normalizer.invocationID(from: "call_abc123")
		XCTAssertNotNil(a)
		XCTAssertEqual(a, b)
		XCTAssertNotEqual(a, normalizer.invocationID(from: "call_other"))
	}

	/// A host policy that matches its server name exactly, as provider server
	/// keys are case-sensitive, and records every identifier it is asked about.
	private final class CaseSensitivePolicy: CodexToolNamePolicy {
		private let seen = Mutex<[String]>([])
		var seenIdentifiers: [String] { seen.withLock { $0 } }
		var mcpServerName: String { "RepoPrompt" }
		func hasExplicitServerPrefix(_ rawName: String) -> Bool {
			rawName.hasPrefix("mcp__RepoPrompt__")
		}
		func matchesServerIdentifier(_ rawValue: String?) -> Bool {
			if let rawValue { seen.withLock { $0.append(rawValue) } }
			return rawValue == "RepoPrompt"
		}
		func normalizeToolName(_ rawName: String) -> String { rawName }
	}

	// https://github.com/ajmcclary/CodexRuntimeKit/issues/1
	func testServerIdentifierReachesPolicyAsConfigured() {
		let policy = CaseSensitivePolicy()
		let normalizer = CodexToolEventNormalizer(toolNamePolicy: policy)
		let candidate: [String: Any] = [
			"name": "read_file",
			"serverName": "  RepoPrompt "
		]
		XCTAssertEqual(normalizer.normalizedToolName(from: candidate), "mcp__RepoPrompt__read_file")
		XCTAssertEqual(policy.seenIdentifiers, ["RepoPrompt"])
	}

	func testMCPPrefixMatchStaysCaseInsensitive() {
		let policy = CaseSensitivePolicy()
		let normalizer = CodexToolEventNormalizer(toolNamePolicy: policy)
		let candidate: [String: Any] = [
			"name": "read_file",
			"toolName": "mcp__repoprompt__read_file"
		]
		XCTAssertEqual(normalizer.normalizedToolName(from: candidate), "mcp__RepoPrompt__read_file")
	}
}
