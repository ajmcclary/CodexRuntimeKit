import AgentRuntimeKit
import Foundation

// The neutral Codex runtime event stream vocabulary, moved from
// CodexNativeSessionController's nested types (2026-07-17). Payload types are
// AgentRuntimeCore user-interaction models plus the neutral value types in
// this module; nothing here references the controller, MCP services, or
// view models.

public struct CodexReasoningDeltaPayload: Sendable, Equatable {
	public enum Kind: Sendable, Equatable {
		case summary
		case text
	}

	public let text: String
	public let kind: Kind
	public let itemID: String?
	public let groupID: String?
	public let index: Int?

	public init(
		text: String,
		kind: Kind,
		itemID: String?,
		groupID: String?,
		index: Int?
	) {
		self.text = text
		self.kind = kind
		self.itemID = itemID
		self.groupID = groupID
		self.index = index
	}
}

/// New information about a command that is still running. Match it to a command by
/// invocation ID or, failing that, process ID.
public struct CodexCommandExecutionRunningUpdate: Sendable {
	public let invocationID: UUID?
	public let processID: String?
	/// Sanitized output to append, or `nil` when the update has no visible output.
	public let appendedOutput: String?
	/// Whether the update came from an empty `stdin` write, which polls the process.
	public let sealsAssistantBoundary: Bool

	public init(
		invocationID: UUID?,
		processID: String?,
		appendedOutput: String?,
		sealsAssistantBoundary: Bool = false
	) {
		self.invocationID = invocationID
		self.processID = processID
		self.appendedOutput = appendedOutput
		self.sealsAssistantBoundary = sealsAssistantBoundary
	}
}

/// Evidence that Codex is still working, for resetting stall timers or showing
/// status. It doesn't carry the notification's full content.
public struct CodexLivenessActivity: Sendable, Equatable {
	public enum Kind: String, Sendable, Equatable {
		case threadStatusChanged = "thread-status-changed"
		case turnPlanUpdated = "turn-plan-updated"
		case turnDiffUpdated = "turn-diff-updated"
		case itemPlanDelta = "item-plan-delta"
		case mcpToolProgress = "mcp-tool-progress"
		case commandOrProcessOutput = "command-or-process-output"
		case processExited = "process-exited"
		case hookLifecycle = "hook-lifecycle"
		case warning
		case deprecationNotice = "deprecation-notice"
		case serverRequestResolved = "server-request-resolved"
		/// A turn or item notification this package doesn't recognize, such as a
		/// new kind of item. ``CodexLivenessActivity/method`` says what arrived.
		case unknownScoped = "unknown-scoped"
	}

	public let kind: Kind
	public let method: String
	public let threadID: String?
	public let turnID: String?
	public let itemID: String?
	public let activeFlags: [String]
	public let message: String?

	public init(
		kind: Kind,
		method: String,
		threadID: String?,
		turnID: String?,
		itemID: String?,
		activeFlags: [String],
		message: String?
	) {
		self.kind = kind
		self.method = method
		self.threadID = threadID
		self.turnID = turnID
		self.itemID = itemID
		self.activeFlags = activeFlags
		self.message = message
	}
}

public struct CodexErrorNotification: Sendable, Equatable {
	public let message: String
	public let willRetry: Bool
	public let threadID: String?
	public let turnID: String?
	/// `codexErrorInfo` (Phase 7d), e.g. `usageLimitExceeded`.
	public let errorInfo: String?

	public init(
		message: String,
		willRetry: Bool,
		threadID: String?,
		turnID: String?,
		errorInfo: String? = nil
	) {
		self.message = message
		self.willRetry = willRetry
		self.threadID = threadID
		self.turnID = turnID
		self.errorInfo = errorInfo
	}
}

/// One event in a Codex session, independent of the notification that carried it.
///
/// This is shared vocabulary: the parsers in this package return their own types,
/// and the host chooses which events to emit. Cases may be added before 1.0, so
/// include a `default` when switching over events you don't handle.
public enum CodexRuntimeEvent: Sendable {
	case assistantDelta(String)
	case reasoningDelta(CodexReasoningDeltaPayload)
	case tokenUsage(AgentContextUsage)
	/// The same notification as `.tokenUsage`, with its turn and breakdown (Phase 3).
	case turnTokenUsage(CodexTurnTokenUsage)
	case turnStarted(turnID: String?)
	case turnCompleted(turnID: String?, status: CodexTurnStatus)
	case contextCompacted(turnID: String?)
	case approvalRequest(AgentApprovalRequest)
	case permissionsRequest(AgentPermissionsRequest)
	case requestUserInput(AgentRequestUserInputRequest)
	case mcpElicitationRequest(AgentMCPElicitationRequest)
	case serverRequestIssue(CodexServerRequestIssue)
	/// A tool started. Pair it with its result by `invocationID`, which is `nil`
	/// when Codex sent no usable ID. Values are as described by
	/// ``CodexToolEventNormalizer/ToolLifecycleEvent``.
	case toolCall(name: String, invocationID: UUID?, argsJSON: String?)
	/// A tool finished, or a file change reported more output. `resultJSON` may be
	/// plain text, and `isError` is `nil` when the outcome is unknown.
	case toolResult(name: String, invocationID: UUID?, argsJSON: String?, resultJSON: String, isError: Bool?)
	/// Progress from a running command. Its completion arrives as a `toolResult`.
	case commandExecutionRunning(CodexCommandExecutionRunningUpdate)
	/// Codex is working, with nothing more specific to report.
	case livenessActivity(CodexLivenessActivity)
	/// An error Codex reported. Check `willRetry` before treating the turn as failed.
	case errorNotification(CodexErrorNotification)
	/// `account/rateLimits/updated` (Phase 7d).
	case rateLimits(CodexRateLimitSnapshot)
	case error(String)
	case system(String)
}
