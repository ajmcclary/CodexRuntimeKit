// swift-tools-version: 6.3
import Foundation
import PackageDescription

/// A first-party dependency. Beside a checkout of the dependency (both packages
/// checked out as git submodules of one repository, in one directory) this is
/// that checkout, so a build that also names it by path sees one location for
/// the package. Anywhere else (a clone of this repository alone, or this
/// package resolved by URL) it is the published release. Set
/// `KIT_DEPENDENCIES=url` to get the release in either case.
func firstParty(_ directory: String, _ release: Package.Dependency) -> Package.Dependency {
    let here = Context.packageDirectory
    let files = FileManager.default
    guard ProcessInfo.processInfo.environment["KIT_DEPENDENCIES"] != "url",
          files.fileExists(atPath: "\(here)/../../.gitmodules"),
          files.fileExists(atPath: "\(here)/../\(directory)/Package.swift")
    else { return release }
    return .package(path: "../\(directory)")
}

// CodexRuntimeKit — Codex-specific, UI-free runtime vocabulary and
// deterministic protocol semantics.
//
// Promoted verbatim out of RepoPrompt's internal RepoPromptCore package
// (its CodexRuntimeCore target) as the fifth extraction of the migrate.md
// package map and the first provider-runtime promotion (staged-plan
// step 5). RepoPromptCore's CodexRuntimeCore target is now an @_exported
// re-export shim over this package (the AgentRuntimeKit /
// PromptAssemblyKit / ApplyEditsKit promotion precedent).
//
// Scope: session/thread/turn references and snapshots (CodexSessionRef,
// CodexThreadSnapshot, CodexTurnStatus); thread goals and the goal/slash
// -command policies; the neutral runtime-event enum with its reasoning/
// liveness/error payloads; Codex JSON values and safe access/parsing
// helpers (CodexJSONValue, CodexJSONAccess); server-request and
// notification interpretation (CodexServerRequestParser,
// CodexNotificationInterpreter); tool-event normalization behind the
// CodexToolNamePolicy port (CodexToolEventNormalizer and its parsing/
// payload helpers); compatibility, admission, and version semantics
// (CodexCliVersion, CodexCompatibilityPolicy, capability probes, known
// divergences, CodexExperimentalAdmission) including the generated
// CodexProtocolLockSnapshot (regenerated only via RepoPrompt's
// Scripts/update-codex-protocol); and the pure backoff, command-execution,
// and model-upgrade policies.
//
// Deliberately OUT of scope (CodexAppServerKit and the host app): the
// Codex app-server process transport, JSON-RPC codec, stdout stream
// framing, pending-request store, process launch and PID ownership, and
// termination policy (all owned by CodexAppServerKit, which does not
// depend on this package); CLI launch profiles, executable resolution and
// environment composition, authentication/refresh execution, provider
// selection, app settings and recovery policy, AgentChatItem projection,
// persistence, and all UI. This package is intentionally Codex-specific —
// provider-neutral agent vocabulary lives in AgentRuntimeKit below it.
//
// One package dependency: AgentRuntimeKit (CodexAppServerRequestID, the
// approval/permissions/user-input/elicitation request models,
// AgentContextUsage, and AgentSessionRunState cross the boundary in
// public signatures).
//
// Swift 6 language mode with StrictConcurrency (2026-07-25 migration).
// The package is pure value types plus one caller-isolated reference type
// (CodexToolEventNormalizer), so the Swift 6 checker enforces the
// isolation model that was previously only documented in comments.
// Platform floor: macOS 27 / iOS 27 (string form — the .v27 enum case
// would require tools-version 6.4).
let swiftSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .enableExperimentalFeature("StrictConcurrency")
]

let package = Package(
    name: "CodexRuntimeKit",
    platforms: [
        .macOS("27.0"),
        .iOS("27.0")
    ],
    products: [
        .library(name: "CodexRuntimeKit", targets: ["CodexRuntimeKit"])
    ],
    dependencies: [
        // Provider-neutral agent vocabulary consumed in public signatures.
        // Prerelease lower bound named explicitly (SwiftPM only resolves
        // prerelease tags when the requirement names one — ProcessKit rule).
        firstParty(
            "AgentRuntimeKit",
            .package(url: "https://github.com/ajmcclary/AgentRuntimeKit.git", .upToNextMinor(from: "0.1.0-beta.3"))
        )
    ],
    targets: [
        .target(
            name: "CodexRuntimeKit",
            dependencies: [.product(name: "AgentRuntimeKit", package: "AgentRuntimeKit")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "CodexRuntimeKitTests",
            dependencies: ["CodexRuntimeKit"],
            swiftSettings: swiftSettings
        )
    ]
)
