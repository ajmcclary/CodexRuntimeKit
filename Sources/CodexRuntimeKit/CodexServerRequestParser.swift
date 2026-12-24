import AgentRuntimeKit
import Foundation

/// Server-request method classification, moved from
/// CodexNativeSessionController's private ServerRequestRouting (2026-07-17).
public enum CodexServerRequestRouting: Sendable, Equatable {
	case approval
	case requestUserInput
	case authTokensRefresh
	case mcpElicitation
	case permissions
	case dynamicToolUnsupported
	case unknownUnsupported
}

/// Pure parsing of Codex app-server server-requests: method classification
/// plus approval, permissions, request-user-input, MCP-elicitation, and
/// auth-refresh payload parsing. Moved from CodexNativeSessionController's
/// statics (2026-07-17); bodies unchanged apart from helper qualification and
/// Codex-prefixed types. RepoPrompt policy (MCPIntegrationHelper matching,
/// computer-use auto-approval, response transmission, issue emission) stays
/// app-side.
public enum CodexServerRequestParser {
	public static func classifyMethod(_ method: String) -> CodexServerRequestRouting {
		switch method {
		case "item/tool/requestUserInput":
			return .requestUserInput
		case "account/chatgptAuthTokens/refresh":
			return .authTokensRefresh
		case "mcpServer/elicitation/request":
			return .mcpElicitation
		case "item/permissions/requestApproval":
			return .permissions
		case "item/tool/call":
			return .dynamicToolUnsupported
		case "item/commandExecution/requestApproval",
			"item/fileChange/requestApproval",
			"applyPatchApproval",
			"execCommandApproval":
			return .approval
		default:
			return method.lowercased().contains("requestapproval") ? .approval : .unknownUnsupported
		}
	}
	public static func parseChatgptAuthTokensRefreshRequest(
		requestID: CodexAppServerRequestID,
		params: [String: Any]
	) -> CodexChatgptAuthTokensRefreshRequest? {
		guard let reasonRaw = CodexJSONAccess.firstString(in: params, keys: ["reason"])?
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.lowercased(),
			reasonRaw == "unauthorized" else {
			return nil
		}
		return CodexChatgptAuthTokensRefreshRequest(
			requestID: requestID,
			reason: .unauthorized,
			previousAccountID: CodexJSONAccess.firstString(in: params, keys: ["previousAccountId", "previous_account_id"])
		)
	}
	public static func parseRequestUserInputRequest(
		requestID: CodexAppServerRequestID,
		method: String,
		params: [String: Any],
		activeThreadID: String?,
		currentTurnID: String?
	) -> AgentRequestUserInputRequest? {
		let explicitThreadID = CodexNotificationInterpreter.notificationThreadID(from: params)
			?? CodexJSONAccess.firstString(in: params, keys: ["thread"])
		if let activeThreadID, let explicitThreadID, explicitThreadID != activeThreadID {
			return nil
		}
		guard let threadID = explicitThreadID ?? activeThreadID, !threadID.isEmpty else {
			return nil
		}
		guard let turnID = CodexNotificationInterpreter.notificationTurnID(from: params) ?? currentTurnID,
			!turnID.isEmpty,
			let itemID = CodexNotificationInterpreter.notificationItemID(from: params),
			!itemID.isEmpty,
			let rawQuestions = params["questions"] as? [Any],
			!rawQuestions.isEmpty
		else {
			return nil
		}

		var parsedQuestions: [AgentRequestUserInputQuestion] = []
		var seenQuestionIDs = Set<String>()
		for rawQuestion in rawQuestions {
			guard let question = rawQuestion as? [String: Any] else {
				return nil
			}
			guard let questionID = CodexJSONAccess.firstString(in: question, keys: ["id"]),
				!questionID.isEmpty,
				let header = CodexJSONAccess.firstString(in: question, keys: ["header"]),
				!header.isEmpty,
				let questionText = CodexJSONAccess.firstString(in: question, keys: ["question"]),
				!questionText.isEmpty,
				!seenQuestionIDs.contains(questionID)
			else {
				return nil
			}
			seenQuestionIDs.insert(questionID)

			let rawOptions = question["options"] as? [Any] ?? []
			var options: [AgentRequestUserInputOption] = []
			for rawOption in rawOptions {
				guard let option = rawOption as? [String: Any],
					let label = CodexJSONAccess.firstString(in: option, keys: ["label"]),
					!label.isEmpty,
					let description = CodexJSONAccess.firstString(in: option, keys: ["description"]),
					!description.isEmpty
				else {
					return nil
				}
				options.append(.init(label: label, description: description))
			}

			parsedQuestions.append(
				.init(
					id: questionID,
					header: header,
					question: questionText,
					isOther: CodexJSONAccess.boolScalarValue(from: question["isOther"]) ?? CodexJSONAccess.boolScalarValue(from: question["is_other"]) ?? false,
					isSecret: CodexJSONAccess.boolScalarValue(from: question["isSecret"]) ?? CodexJSONAccess.boolScalarValue(from: question["is_secret"]) ?? false,
					options: options
				)
			)
		}

		return AgentRequestUserInputRequest(
			requestID: requestID,
			method: method,
			threadID: threadID,
			turnID: turnID,
			itemID: itemID,
			questions: parsedQuestions
		)
	}

	// MARK: - Approval fields

	/// The objects that hold an approval's fields: the request body, its
	/// envelopes, and an `item` directly inside one, outermost first. Nothing
	/// deeper is part of the request.
	private static func approvalObjects(in params: [String: Any]) -> [[String: Any]] {
		CodexNotificationInterpreter.notificationEnvelopeDictionaries(from: params).flatMap { envelope in
			[envelope] + [envelope["item"] as? [String: Any]].compactMap { $0 }
		}
	}

	private static func approvalFields(_ object: [String: Any], keys: [String]) -> [String: Any] {
		let normalizedKeys = Set(keys.map(CodexJSONAccess.normalizeApprovalKey))
		return object.filter { normalizedKeys.contains(CodexJSONAccess.normalizeApprovalKey($0.key)) }
	}

	/// Every value the object has for `keys`, in the order of `keys`.
	private static func approvalValues(_ object: [String: Any], keys: [String]) -> [Any] {
		keys.flatMap { key in
			approvalFields(object, keys: [key]).sorted { $0.key < $1.key }.map(\.value)
		}
	}

	/// The value as text, or `nil` when it isn't text, a number or a list of strings.
	private static func approvalText(_ value: Any) -> String? {
		CodexJSONAccess.stringScalarValue(from: value)
	}

	private static func approvalString(in params: [String: Any], keys: [String]) -> String? {
		for object in approvalObjects(in: params) {
			let usable = approvalFields(object, keys: keys).filter { approvalText($0.value) != nil }
			if let value = CodexJSONAccess.firstString(in: usable, keys: keys) {
				return value
			}
		}
		return nil
	}

	private static func approvalJSON(in params: [String: Any], keys: [String]) -> String? {
		for object in approvalObjects(in: params) {
			if let value = CodexJSONAccess.firstJSONString(in: approvalFields(object, keys: keys), keys: keys) {
				return value
			}
		}
		return nil
	}

	/// The command as text. One in an unexpected shape is returned as JSON
	/// instead of being replaced by another field.
	private static func approvalCommand(in params: [String: Any]) -> String? {
		let keys = ["command", "cmd", "rawCommand", "shellCommand", "argv", "args", "exec", "script"]
		for object in approvalObjects(in: params) {
			for value in approvalValues(object, keys: keys) {
				if let text = approvalText(value) {
					return text
				}
				let isEmpty = value is NSNull || value is String || (value as? [String])?.allSatisfy {
					$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
				} == true
				if !isEmpty {
					return CodexJSONAccess.encodeJSONObjectString(value) ?? String(describing: value)
				}
			}
		}
		return nil
	}

	/// The outermost `permissions` value, or `nil` if it isn't an object. A later
	/// one is never used in its place.
	private static func approvalPermissions(in params: [String: Any]) -> [String: Any]? {
		approvalObjects(in: params).lazy
			.compactMap { approvalValues($0, keys: ["permissions"]).first }
			.first as? [String: Any]
	}

	public static func parsePermissionsRequest(
		requestID: CodexAppServerRequestID,
		method: String,
		params: [String: Any],
		activeThreadID: String?,
		currentTurnID: String?
	) -> AgentPermissionsRequest? {
		let explicitThreadID = CodexNotificationInterpreter.notificationThreadID(from: params)
			?? CodexJSONAccess.firstString(in: params, keys: ["thread"])
		if let activeThreadID, let explicitThreadID, explicitThreadID != activeThreadID {
			return nil
		}
		guard let threadID = explicitThreadID ?? activeThreadID, !threadID.isEmpty else {
			return nil
		}
		guard let turnID = CodexNotificationInterpreter.notificationTurnID(from: params) ?? currentTurnID,
			!turnID.isEmpty,
			let itemID = CodexNotificationInterpreter.notificationItemID(from: params),
			!itemID.isEmpty,
			let cwd = approvalString(in: params, keys: ["cwd"]),
			!cwd.isEmpty,
			let permissionsObject = approvalPermissions(in: params),
			!permissionsObject.isEmpty,
			let permissionsJSON = CodexJSONAccess.encodeJSONObjectString(permissionsObject)
		else {
			return nil
		}

		let reason = approvalString(in: params, keys: ["reason"])
		let permissionsID = AgentPermissionsRequest.stableID(
			requestID: requestID,
			method: method,
			threadID: threadID,
			turnID: turnID,
			itemID: itemID
		)
		let detailSeed = permissionsID.uuidString
		var details: [AgentApprovalDetail] = []
		var detailIndex = 0
		func appendDetail(label: String, value: String, isCode: Bool = false) {
			details.append(
				AgentApprovalDetail(
					id: AgentApprovalDetail.stableID(
						requestSeed: detailSeed,
						index: detailIndex,
						label: label,
						value: value,
						isCode: isCode
					),
					label: label,
					value: value,
					isCode: isCode
				)
			)
			detailIndex += 1
		}
		appendDetail(label: "Approval Type", value: "permissions")
		appendDetail(label: "Working Directory", value: cwd, isCode: true)
		if let reason, !reason.isEmpty {
			appendDetail(label: "Reason", value: reason)
		}
		appendDetail(label: "Requested Permissions", value: permissionsJSON, isCode: true)

		return AgentPermissionsRequest(
			id: permissionsID,
			requestID: requestID,
			method: method,
			threadID: threadID,
			turnID: turnID,
			itemID: itemID,
			cwd: cwd,
			reason: reason,
			permissionsJSON: permissionsJSON,
			details: details
		)
	}
	public static func parseApprovalRequest(
		requestID: CodexAppServerRequestID,
		method: String,
		params: [String: Any],
		activeThreadID: String?,
		currentTurnID: String?
	) -> AgentApprovalRequest? {
		let explicitThreadID = CodexNotificationInterpreter.notificationThreadID(from: params)
			?? CodexJSONAccess.firstString(in: params, keys: ["thread"])
		if let activeThreadID, let explicitThreadID, explicitThreadID != activeThreadID {
			return nil
		}
		guard let threadID = explicitThreadID ?? activeThreadID, !threadID.isEmpty else {
			return nil
		}

		let explicitTurnID = CodexNotificationInterpreter.notificationTurnID(from: params)
		let turnID =
			explicitTurnID
			?? currentTurnID
			?? "turn:\(requestID.displayValue)"
		let itemID =
			CodexNotificationInterpreter.notificationItemID(from: params)
			?? "item:\(requestID.displayValue)"
		let stableTurnID = explicitTurnID ?? "turn:\(requestID.displayValue)"

		let reason = approvalString(in: params, keys: ["reason", "message", "prompt", "description"])
		let command = approvalCommand(in: params)
		let cwd = approvalString(
			in: params,
			keys: ["cwd", "workingDirectory", "working_directory", "workdir", "directory"]
		)
		let grantRoot = approvalString(in: params, keys: ["grantRoot", "grant_root"])
		let proposedExecpolicyAmendmentJSON = approvalJSON(
			in: params,
			keys: ["proposedExecpolicyAmendment", "proposed_execpolicy_amendment", "execpolicyAmendment", "execpolicy_amendment"]
		)
		let commandActionsJSON = approvalJSON(
			in: params,
			keys: ["commandActions", "command_actions", "actions"]
		)

		let methodNormalized = CodexJSONAccess.normalizeApprovalKey(method)
		let kind: AgentApprovalKind = {
			if methodNormalized.contains("filechange") || methodNormalized.contains("file_change") {
				return .fileChange
			}
			if methodNormalized.contains("commandexecution") || methodNormalized.contains("command") {
				return .commandExecution
			}
			if command?.isEmpty == false {
				return .commandExecution
			}
			return .fileChange
		}()

		let approvalID = AgentApprovalRequest.stableID(
			requestID: .codex(requestID),
			method: method,
			kind: kind,
			threadID: threadID,
			turnID: stableTurnID,
			itemID: itemID
		)
		let detailSeed = approvalID.uuidString
		var details: [AgentApprovalDetail] = []
		var detailIndex = 0
		func appendDetail(label: String, value: String, isCode: Bool = false) {
			details.append(
				AgentApprovalDetail(
					id: AgentApprovalDetail.stableID(
						requestSeed: detailSeed,
						index: detailIndex,
						label: label,
						value: value,
						isCode: isCode
					),
					label: label,
					value: value,
					isCode: isCode
				)
			)
			detailIndex += 1
		}
		if let reason, !reason.isEmpty {
			appendDetail(label: "Reason", value: reason)
		}
		if let command, !command.isEmpty {
			appendDetail(label: "Command", value: command, isCode: true)
		}
		if let cwd, !cwd.isEmpty {
			appendDetail(label: "Working Directory", value: cwd, isCode: true)
		}
		if let grantRoot, !grantRoot.isEmpty {
			appendDetail(label: "Grant Root", value: grantRoot, isCode: true)
		}
		if let commandActionsJSON, !commandActionsJSON.isEmpty {
			appendDetail(label: "Command Actions", value: commandActionsJSON, isCode: true)
		}
		if let proposedExecpolicyAmendmentJSON, !proposedExecpolicyAmendmentJSON.isEmpty {
			appendDetail(label: "Execpolicy Amendment", value: proposedExecpolicyAmendmentJSON, isCode: true)
		}
		if details.isEmpty {
			appendDetail(label: "Method", value: method, isCode: true)
		}

		return AgentApprovalRequest(
			id: approvalID,
			requestID: .codex(requestID),
			method: method,
			kind: kind,
			threadID: threadID,
			turnID: turnID,
			itemID: itemID,
			reason: reason,
			command: command,
			cwd: cwd,
			grantRoot: grantRoot,
			proposedExecpolicyAmendmentJSON: proposedExecpolicyAmendmentJSON,
			details: details
		)
	}

	// MARK: - Elicitation fields

	/// The first match in the request body or one of its envelopes, outermost
	/// first. Other nested objects, such as the schema, aren't searched.
	private static func elicitationString(in params: [String: Any], keys: [String]) -> String? {
		for object in CodexNotificationInterpreter.notificationEnvelopeDictionaries(from: params) {
			let usable = object.filter { CodexJSONAccess.stringScalarValue(from: $0.value) != nil }
			if let value = CodexJSONAccess.firstString(in: usable, keys: keys) {
				return value
			}
		}
		return nil
	}

	/// Like `elicitationString`, for a value that is itself an object, a list or
	/// a string.
	private static func elicitationJSON(in params: [String: Any], keys: [String]) -> String? {
		let normalizedKeys = Set(keys.map(CodexJSONAccess.normalizeApprovalKey))
		for object in CodexNotificationInterpreter.notificationEnvelopeDictionaries(from: params) {
			let fields = object.filter { normalizedKeys.contains(CodexJSONAccess.normalizeApprovalKey($0.key)) }
			if let value = CodexJSONAccess.firstJSONString(in: fields, keys: keys) {
				return value
			}
		}
		return nil
	}

	public static func parseMCPElicitationRequest(
		requestID: CodexAppServerRequestID,
		method: String,
		params: [String: Any],
		activeThreadID: String?,
		currentTurnID: String?
	) -> AgentMCPElicitationRequest? {
		guard let rawParamsJSON = CodexJSONAccess.encodeJSONObjectString(params) else {
			return nil
		}
		let threadID = CodexNotificationInterpreter.notificationThreadID(from: params)
			?? elicitationString(in: params, keys: ["threadId", "thread_id", "thread", "conversationId", "conversation_id"])
			?? activeThreadID
			?? "thread:\(requestID.displayValue)"
		let turnID = CodexNotificationInterpreter.notificationTurnID(from: params)
			?? elicitationString(in: params, keys: ["turnId", "turn_id", "turn"])
			?? currentTurnID
			?? "turn:\(requestID.displayValue)"
		let itemID = CodexNotificationInterpreter.notificationItemID(from: params)
			?? elicitationString(in: params, keys: ["itemId", "item_id", "item", "callId", "call_id", "invocationId", "invocation_id"])
			?? "item:\(requestID.displayValue)"
		let serverName = elicitationString(
			in: params,
			keys: ["server", "serverName", "server_name", "mcpServer", "mcp_server", "mcpServerName", "mcp_server_name"]
		)
		let toolName = elicitationString(
			in: params,
			keys: ["tool", "toolName", "tool_name", "name"]
		)
		let title = elicitationString(in: params, keys: ["title"])
			?? "MCP Elicitation Requested"
		let prompt = elicitationString(in: params, keys: ["prompt", "reason", "description"])
		let message = elicitationString(in: params, keys: ["message"])
		let schemaJSON = elicitationJSON(
			in: params,
			keys: ["schema", "contentSchema", "content_schema", "requestedSchema", "requested_schema"]
		)
		let defaultContentJSON = elicitationJSON(
			in: params,
			keys: ["defaultContent", "default_content", "content"]
		)
		let requestSeed = "mcp-elicitation|\(requestID.displayValue)|\(method)|\(threadID)|\(turnID)|\(itemID)"
		var details: [AgentApprovalDetail] = []
		func appendDetail(_ label: String, _ value: String?, isCode: Bool = false) {
			guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }
			details.append(.init(
				id: AgentApprovalDetail.stableID(
					requestSeed: requestSeed,
					index: details.count,
					label: label,
					value: value,
					isCode: isCode
				),
				label: label,
				value: value,
				isCode: isCode
			))
		}
		appendDetail("Server", serverName)
		appendDetail("Tool", toolName)
		appendDetail("Prompt", prompt ?? message)
		appendDetail("Schema", schemaJSON, isCode: true)
		appendDetail("Default Content", defaultContentJSON, isCode: true)
		appendDetail("Raw Request", rawParamsJSON, isCode: true)
		return AgentMCPElicitationRequest(
			requestID: requestID,
			method: method,
			threadID: threadID,
			turnID: turnID,
			itemID: itemID,
			serverName: serverName,
			toolName: toolName,
			title: title,
			prompt: prompt,
			message: message,
			schemaJSON: schemaJSON,
			defaultContentJSON: defaultContentJSON,
			rawParamsJSON: rawParamsJSON,
			details: details
		)
	}
}
