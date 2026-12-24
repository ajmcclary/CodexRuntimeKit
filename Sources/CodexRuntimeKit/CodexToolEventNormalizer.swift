import Foundation
import Synchronization

/// The host application's MCP tool-name knowledge the tool-event parsers
/// need, injected so CodexRuntimeCore stays free of both the app's helper
/// types and its product vocabulary. RepoPrompt specifics live solely in the
/// app-side adapter (MCPIntegrationHelperToolNamePolicy).
///
/// Requirements are called synchronously while parsing, on the caller's
/// isolation. Answer from memory rather than doing I/O.
public protocol CodexToolNamePolicy: Sendable {
	/// The MCP server name whose tools the host application treats as its own.
	/// It becomes the `<server>` in emitted `mcp__<server>__<tool>` names.
	var mcpServerName: String { get }
	/// Whether the raw tool name already carries an explicit server prefix.
	func hasExplicitServerPrefix(_ rawName: String) -> Bool
	/// Whether a server identifier from the wire refers to the host's server.
	/// The value is trimmed but keeps its original case.
	func matchesServerIdentifier(_ rawValue: String?) -> Bool
	/// Canonicalizes a raw tool name for the host's server. `rawName` may still
	/// carry a server prefix; strip it here, because the parser always adds
	/// `mcp__<server>__` in front of the returned name.
	func normalizeToolName(_ rawName: String) -> String
}


/// Sole owner of the Codex tool-event correlation state that previously lived
/// as four collections on CodexNativeSessionController (2026-07-17):
///
/// - file-change stream state (`fileChangeStateByItemID`)
/// - terminal file-item IDs (`terminalFileChangeItemIDs`)
/// - command-family mirror state (`commandExecutionMirrorStateByItemID`)
/// - emitted-event deduplication (`emittedToolEventDedupKeys`)
///
/// Keep one instance per Codex session, and call it synchronously; nothing here
/// suspends. Each access to the correlation state is locked, so sharing the
/// instance is memory-safe, but a parser can read and then write that state in
/// separate steps. Feed one session's notifications in arrival order, from one
/// isolation, or concurrent deltas for the same item can lose output.
///
/// The clock is injected so mirror-state TTL pruning is testable. Reset
/// operations are explicit so the lifecycle semantics stay visible at call
/// sites:
///
/// - `resetForTurnBoundary` — turn started/completed clears dedup keys only.
/// - `resetMirrorForBinding` — binding begin/cancel clears mirror state only.
/// - `resetForThreadRestore` — snapshot restore clears both stream-state
///   collections and mirror state, keeping capacity; dedup keys survive.
/// - `resetAll` — shutdown; releases everything.
///
/// The full tool-event parsing surface lives on this type (see the Parsing
/// and Payloads extensions); AgentChatItem projection, persisted-rollout
/// reconciliation, and transcript concerns stay app-side.
public final class CodexToolEventNormalizer: Sendable {
	/// What is known so far about one in-flight file change. The parsers keep it
	/// current; hosts normally only read it.
	public struct FileChangeStreamState: Sendable {
		/// The item ID exactly as it appeared on the wire.
		public let itemID: String
		public let invocationID: UUID?
		/// A summary of the changed paths, or `nil` if no usable change was reported.
		public var argsJSON: String?
		/// The most recent result payload, which later output deltas build on.
		public var latestResultJSON: String?
		/// Sanitized output so far, limited to its tail as described by
		/// ``CodexToolEventNormalizer/cappedRunningOutput(_:)``.
		public var accumulatedOutput: String
		public var status: String

		public init(
			itemID: String,
			invocationID: UUID?,
			argsJSON: String?,
			latestResultJSON: String?,
			accumulatedOutput: String,
			status: String
		) {
			self.itemID = itemID
			self.invocationID = invocationID
			self.argsJSON = argsJSON
			self.latestResultJSON = latestResultJSON
			self.accumulatedOutput = accumulatedOutput
			self.status = status
		}
	}

	/// The two notification families that can describe the same command.
	///
	/// Codex may report one command through both. Passing each event's family to
	/// ``shouldAcceptCommandExecutionEvent(itemID:family:now:)`` keeps whichever
	/// family arrived first and rejects its mirror.
	public enum CommandExecutionEventFamily: Sendable {
		/// `codex/event/exec_command_*` notifications.
		case raw
		/// `item/*` notifications carrying a `commandExecution` item.
		case normalized
	}

	private struct CommandExecutionMirrorState: Sendable {
		let family: CommandExecutionEventFamily
		var lastSeenAt: Date
	}

	private static let commandExecutionMirrorStateTTL: TimeInterval = 30 * 60
	private static let maxCommandExecutionMirrorEntries = 512

	private let clock: @Sendable () -> Date
	/// Injected RepoPrompt tool-name knowledge; consumed by the parser
	/// tranche as tool-name normalization moves into this type.
	let toolNamePolicy: CodexToolNamePolicy
	/// Injected debug sink (the app's logCodexDebug). Takes an unevaluated
	/// producer so interpolation stays lazy when debug logging is disabled;
	/// call through the `debugLog(_:)` autoclosure convenience.
	let debugLogProducerSink: @Sendable (@escaping @Sendable () -> String) -> Void

	/// Sole owner of this type's mutable correlation state.
	///
	/// These four collections were plain unsynchronized properties on a class
	/// handed to the Codex controller, which shares it across its inbound pump
	/// tasks. Unsynchronized `Dictionary`/`Set` storage under concurrent
	/// mutation corrupts rather than merely racing — the same defect that
	/// produced the intermittent `CodexRPCRequestStore` SIGSEGV before
	/// 0.1.0-beta.2. The lock is never held across a call-out.
	private struct State: Sendable {
		var fileChangeStateByItemID: [String: FileChangeStreamState] = [:]
		var terminalFileChangeItemIDs: Set<String> = []
		var commandExecutionMirrorStateByItemID: [String: CommandExecutionMirrorState] = [:]
		var emittedToolEventDedupKeys: Set<String> = []
	}

	private let state = Mutex(State())

	/// Creates a normalizer with no correlation state.
	///
	/// - Parameters:
	///   - toolNamePolicy: Decides which MCP tools belong to the host's server.
	///   - clock: The time source for expiring command-family records.
	///   - debugLog: Receives a message producer. Call it only when logging is
	///     enabled; the message isn't built otherwise. Messages can include tool
	///     names and status words from the wire. The default discards them.
	public init(
		toolNamePolicy: CodexToolNamePolicy,
		clock: @escaping @Sendable () -> Date = { Date() },
		debugLog: @escaping @Sendable (@escaping @Sendable () -> String) -> Void = { _ in }
	) {
		self.toolNamePolicy = toolNamePolicy
		self.clock = clock
		self.debugLogProducerSink = debugLog
	}

	/// Lazy logging convenience: the message expression is wrapped, handed to
	/// the sink as a producer, and built only if the sink decides to log.
	func debugLog(_ message: @autoclosure @escaping @Sendable () -> String) {
		debugLogProducerSink(message)
	}

	// MARK: - Emitted-event deduplication

	/// The identity used to recognize repeated tool events.
	///
	/// A nonblank `itemID` is used alone, trimmed. Without one, the key combines
	/// the name, arguments and result, so two identical calls that lack IDs share
	/// a key.
	public func toolDedupKey(
		itemID: String?,
		toolName: String,
		argsJSON: String?,
		resultJSON: String?
	) -> String {
		if let itemID = itemID?.trimmingCharacters(in: .whitespacesAndNewlines), !itemID.isEmpty {
			return itemID
		}
		let argsPart = argsJSON ?? ""
		let resultPart = resultJSON ?? ""
		return "\(toolName)|\(argsPart)|\(resultPart)"
	}

	/// Records `key`, returning `true` only the first time it is seen since the
	/// last reset. Emit the event only on `true`.
	///
	/// A call and its result carry the same `dedupKey` when the item has an ID,
	/// so prefix the key with the phase (`"call:…"`, `"result:…"`) or the result
	/// is mistaken for a repeat. Don't gate running output on this: every delta
	/// for an item has the same key.
	///
	/// Was a `contains` test followed by a separate `insert`, so two emitters
	/// racing on one key could both believe they were first and emit the tool
	/// event twice. `insert(_:).inserted` makes it one locked operation.
	public func markToolEventEmitted(key: String) -> Bool {
		state.withLock { $0.emittedToolEventDedupKeys.insert(key).inserted }
	}

	// MARK: - Command-family mirror acceptance

	/// Whether to process a command event, or drop it as the other family's
	/// mirror of a command already being tracked.
	///
	/// An accepted event records its family for the item. Events with a missing
	/// or blank `itemID` can't be correlated and are always accepted.
	/// ``parseToolLifecycleEvent(method:params:)`` makes this check itself for
	/// `.normalized` events. The `parseExecCommand…` methods don't, so check
	/// `.raw` events before calling them.
	///
	/// - Parameters:
	///   - itemID: The command's item or call ID.
	///   - family: The family this event arrived through.
	///   - overrideNow: Overrides the injected clock. A record expires after 30 minutes
	///     without an accepted event.
	public func shouldAcceptCommandExecutionEvent(
		itemID: String?,
		family: CommandExecutionEventFamily,
		now overrideNow: Date? = nil
	) -> Bool {
		guard let trimmedItemID = itemID?.trimmingCharacters(in: .whitespacesAndNewlines),
			!trimmedItemID.isEmpty else {
			return true
		}
		let now = overrideNow ?? clock()
		// Prune, test and record in ONE region. Split apart, two events for the
		// same itemID could both read no existing family and both be accepted,
		// defeating the mirror-family guard entirely.
		return state.withLock { state in
			Self.pruneCommandExecutionMirrorState(&state, now: now)
			if let existing = state.commandExecutionMirrorStateByItemID[trimmedItemID] {
				guard existing.family == family else {
					return false
				}
			}
			state.commandExecutionMirrorStateByItemID[trimmedItemID] = .init(
				family: family,
				lastSeenAt: now
			)
			return true
		}
	}

	/// Static so it can run inside an existing locked region without any risk
	/// of re-entering the (non-recursive) mutex.
	private static func pruneCommandExecutionMirrorState(_ state: inout State, now: Date) {
		let cutoff = now.addingTimeInterval(-Self.commandExecutionMirrorStateTTL)
		state.commandExecutionMirrorStateByItemID = state.commandExecutionMirrorStateByItemID.filter {
			$0.value.lastSeenAt >= cutoff
		}
		let overflow = state.commandExecutionMirrorStateByItemID.count - Self.maxCommandExecutionMirrorEntries
		guard overflow > 0 else { return }
		let oldestKeys = state.commandExecutionMirrorStateByItemID
			.sorted { lhs, rhs in
				lhs.value.lastSeenAt < rhs.value.lastSeenAt
			}
			.prefix(overflow)
			.map(\.key)
		for key in oldestKeys {
			state.commandExecutionMirrorStateByItemID.removeValue(forKey: key)
		}
	}

	// MARK: - File-change stream state

	/// The tracked state for an in-flight file change, or `nil` if it is unknown or complete.
	public func fileChangeState(for itemID: String) -> FileChangeStreamState? {
		state.withLock { $0.fileChangeStateByItemID[itemID] }
	}

	/// Whether the file change completed and hasn't been restarted or reset since.
	public func isFileChangeTerminal(_ itemID: String) -> Bool {
		state.withLock { $0.terminalFileChangeItemIDs.contains(itemID) }
	}

	/// A restarted itemID clears any prior terminal marker so deltas are
	/// accepted again.
	public func fileChangeStreamStarted(_ state: FileChangeStreamState) {
		self.state.withLock {
			$0.terminalFileChangeItemIDs.remove(state.itemID)
			$0.fileChangeStateByItemID[state.itemID] = state
		}
	}

	/// Drops stream state and marks the itemID terminal so late output deltas
	/// are suppressed.
	public func fileChangeStreamCompleted(itemID: String) {
		state.withLock {
			$0.fileChangeStateByItemID.removeValue(forKey: itemID)
			$0.terminalFileChangeItemIDs.insert(itemID)
		}
	}

	/// Replaces an item's stream state without clearing a terminal marker. Use
	/// ``fileChangeStreamStarted(_:)`` to reopen a completed item.
	public func updateFileChangeState(_ state: FileChangeStreamState) {
		self.state.withLock { $0.fileChangeStateByItemID[state.itemID] = state }
	}

	// MARK: - Lifecycle resets

	/// Forgets emitted keys. Call when a turn starts or completes.
	public func resetForTurnBoundary() {
		state.withLock { $0.emittedToolEventDedupKeys.removeAll(keepingCapacity: true) }
	}

	/// Forgets which family owns each command. Call when a thread binding begins or is cancelled.
	public func resetMirrorForBinding() {
		state.withLock { $0.commandExecutionMirrorStateByItemID.removeAll(keepingCapacity: true) }
	}

	/// Forgets file-change and command-family state, but keeps emitted keys.
	/// Call when restoring a thread from a snapshot.
	public func resetForThreadRestore() {
		state.withLock {
			$0.fileChangeStateByItemID.removeAll(keepingCapacity: true)
			$0.terminalFileChangeItemIDs.removeAll(keepingCapacity: true)
			$0.commandExecutionMirrorStateByItemID.removeAll(keepingCapacity: true)
		}
	}

	/// Clears all correlation state. Call at shutdown.
	public func resetAll() {
		state.withLock {
			$0.fileChangeStateByItemID.removeAll(keepingCapacity: false)
			$0.terminalFileChangeItemIDs.removeAll(keepingCapacity: false)
			$0.commandExecutionMirrorStateByItemID.removeAll(keepingCapacity: false)
			$0.emittedToolEventDedupKeys.removeAll(keepingCapacity: false)
		}
	}
}
