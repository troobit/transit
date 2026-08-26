# Project Structure

## Xcode Project
- **Project**: `Transit/Transit.xcodeproj`
- **Scheme**: `Transit`
- **File System Sync**: Enabled — Xcode auto-discovers files from disk, no need to update pbxproj
- **Bundle ID**: `rtob.dev.Transit` (tests: `rtob.dev.TransitTests`, UI tests: `rtob.dev.TransitUITests`)
- **Development team**: `6G974YC4Z2`
- **CloudKit container**: `iCloud.rtob.dev.Transit`

### Identifier scheme (uplifted from upstream)

This fork uses the `rtob.dev` identifier scheme; upstream used `me.nore.ig` (and
`com.arjen.transit.new-task` for the home-screen quick action). All identifiers
were renamed in one pass: bundle IDs and `DEVELOPMENT_TEAM` in the pbxproj,
`BUNDLE_ID` in the Makefile, the quick action type in `Info.plist` and
`QuickActionService`, the OSLog subsystem in `ContainerFactory`, the CloudKit
container in `SyncManager` and `Transit.entitlements`, and the dispatch queue
label in `ConnectivityMonitor`.

Gotchas:

- **CloudKit container must exist in the team account.** The entitlements
  reference `iCloud.rtob.dev.Transit`; if the team provisioning profile doesn't
  include it yet, `make build-macos` fails with "Provisioning profile ... doesn't
  support the iCloud.rtob.dev.Transit iCloud Container". Fix by running the same
  xcodebuild invocation once with `-allowProvisioningUpdates` (registers the
  container and regenerates the profile); after that the plain Makefile targets
  work. Do not empty the icloud-container-identifiers array to force a build.
- **Do not ad-hoc-sign the test bundles on macOS.** Setting
  `CODE_SIGN_IDENTITY[sdk=macosx*] = "-"` on TransitTests makes `make test-quick`
  fail to load the bundle ("mapping process and mapped file (non-platform) have
  different Team IDs") because the host app is team-signed. Leave test targets on
  default automatic signing with the same team.
- CloudKit user data does not migrate across container renames — the new
  container starts empty.

### Upstream reference policy

This repo is a fork of `ArjenSchwarz/transit` (`upstream` remote; push disabled).
Pull from upstream regularly. When upstream changes reintroduce `me.nore.ig` /
`com.arjen` identifiers (e.g. new `Logger` subsystems), re-point them to the
`rtob.dev` scheme during conflict resolution.

Non-identifier references to the upstream developer are handled as follows:

- **Keep as-is**: `LICENSE` (MIT requires retaining the original copyright
  holder, Arjen Schwarz), historical spec documents and `.orbit` transcripts
  (records of upstream work), and `.claude/hooks/session-start.sh`'s rune
  download URL (`ArjenSchwarz/rune` — the `troobit/rune` fork has no release
  binaries).
- **Re-pointed to troobit forks**: README's Orbit link (`troobit/orbit`) and
  `.claude/settings.json`'s claude-remote.sh URL (`troobit/agentic-coding`).

## Targets
1. **Transit** — main app (iOS 26 / macOS 26)
2. **TransitTests** — unit tests using Swift Testing framework
3. **TransitUITests** — UI tests using XCTest

## Source Layout
```
Transit/Transit/
├── TransitApp.swift           # @main entry point
├── Models/                    # SwiftData models (Project, TransitTask)
├── Services/                  # Domain services (TaskService, ProjectService, etc.)
├── Views/
│   ├── Dashboard/             # DashboardView, KanbanBoardView, etc.
│   ├── TaskDetail/            # TaskDetailView, TaskEditView
│   ├── AddTask/               # AddTaskSheet
│   ├── Settings/              # SettingsView, ProjectEditView
│   └── Shared/                # Reusable components
├── Intents/                   # App Intents for CLI integration
├── MCP/                       # MCP server (macOS only) — see mcp-server.md
└── Extensions/                # Color+Codable, Date+TransitHelpers
```

## Services (Domain Layer)

- **StatusEngine** (`Services/StatusEngine.swift`) — Pure logic for task status transitions. All status changes go through `initializeNewTask` or `applyTransition`. Manages `completionDate` and `lastStatusChangeDate` side effects.
- **DisplayIDAllocator** (`Services/DisplayIDAllocator.swift`) — CloudKit-backed counter for sequential display IDs (T-1, T-2...). Uses optimistic locking with `CKModifyRecordsOperation`. Falls back to provisional IDs when offline. Marked `@unchecked Sendable` since it does async CloudKit work off MainActor.
- **TaskService** (`Services/TaskService.swift`) — Coordinates task creation, status changes, and lookups. Uses StatusEngine for transitions and DisplayIDAllocator for IDs. `@MainActor @Observable`.
- **ProjectService** (`Services/ProjectService.swift`) — Project creation, lookup (by ID or case-insensitive name), and active task counting. Returns `Result<Project, ProjectLookupError>` for find operations. `@MainActor @Observable`.
- **ConnectivityMonitor** (`Services/ConnectivityMonitor.swift`) — NWPathMonitor wrapper that tracks connectivity state and fires `onRestore` callback when connectivity transitions from unsatisfied to satisfied. `@Observable @unchecked Sendable` since NWPathMonitor callbacks come from a background queue.
- **SyncManager** (`Services/SyncManager.swift`) — Manages CloudKit sync enabled/disabled preference via UserDefaults (key: `syncEnabled`, shared with SettingsView's `@AppStorage`). Provides `makeModelConfiguration(schema:)` factory that creates the appropriate `ModelConfiguration` based on the sync preference. Sync toggle takes effect on next app launch since `ModelContainer` must be recreated. `@Observable`.
- **ContainerFactory** (`Services/ContainerFactory.swift`) — Creates `ModelContainer` with graceful fallback. Returns `ContainerOutcome` containing the container and any error. On primary init failure, falls back to in-memory container and logs via OSLog. Used by `TransitApp.init()` to avoid crashing on corrupted stores or CloudKit misconfiguration (T-504).

## Navigation

- **NavigationDestination** (`Models/NavigationDestination.swift`) — `Hashable` enum with `.settings`, `.projectEdit(Project)`, `.milestoneEdit`, `.report`, `.acknowledgments`, `.licenseText` cases.
- Root `NavigationStack` is in `TransitApp.swift` with `navigationDestination(for: NavigationDestination.self)`.
- **iOS**: Settings is pushed onto the root NavigationStack via `NavigationLink`.
- **macOS**: Settings opens in a dedicated `Settings` scene window (Cmd+Comma) via `SettingsLink`, with its own `NavigationStack` for sub-navigation (T-51).

## App Entry Point (TransitApp.swift)

- Creates `SyncManager` first, then uses it to build `ModelConfiguration` (CloudKit-enabled or not based on preference).
- `ModelContainer` creation is handled by `ContainerFactory.makeContainer()` which catches init failures and falls back to an in-memory container. On fallback, an alert is shown to the user (T-504).
- CloudKit schema init (`initializeCloudKitSchemaIfNeeded`) only runs when the primary container succeeded (not the in-memory fallback).
- Stores `DisplayIDAllocator` as a property for promotion triggers.
- `ConnectivityMonitor` is started in `init()` with `onRestore` wired to `displayIDAllocator.promoteProvisionalTasks`.
- `ScenePhaseModifier` (private ViewModifier) observes `@Environment(\.scenePhase)` from within a View context (required by SwiftUI — cannot observe scenePhase in the App struct's Scene). Triggers promotion on `.task` (app launch) and `.onChange(of: scenePhase)` when returning to `.active`.
- `SyncManager` and `ConnectivityMonitor` are injected into the environment.
- `MCPSettings`, `MCPToolHandler`, and `MCPServer` are created and wired in `init()` (macOS only). `MCPSettings` and `MCPServer` are injected into the environment for SettingsView.

## Error Types

- **ProjectLookupError** (in `ProjectService.swift`) — `.notFound`, `.ambiguous`, `.noIdentifier`. Will be translated to IntentError codes in stream 3.
- **ProjectMutationError** (in `ProjectService.swift`) — `.invalidName`, `.duplicateName`. Thrown by `createProject`.
- **IntentError** (in `Intents/IntentError.swift`) — JSON-formatted error responses for App Intents. Pre-existing.

## Build & Test
- `make build-macos` / `make build-ios` for building
- `make test-quick` for fast macOS unit tests during development
- `make lint` for SwiftLint (strict mode)
- `.swiftlint.yml` excludes DerivedData (auto-generated files)

### Workspace-local caches (T-1241)

Every `xcodebuild` invocation in the Makefile redirects its caches into
`./DerivedData/` so sandboxed/agent runs don't fail on writes to
`~/.cache/clang/ModuleCache` or `~/Library/Caches/org.swift.swiftpm`.

Two reusable Make vars carry the redirection:

- `XCODEBUILD_CACHE_FLAGS` — `-derivedDataPath` plus
  `CLANG_MODULE_CACHE_PATH=<workspace path>` as an **xcodebuild build-setting
  argument**. Exporting the latter as an environment variable does not set
  Xcode's module-cache build setting.
- `XCODEBUILD_ENV` — `XDG_CACHE_HOME`, `TMPDIR`, and
  `SWIFTPM_MODULECACHE_OVERRIDE`. The SwiftPM override keeps manifest compiler
  modules and `*.dia` diagnostics out of `~/Library/Caches/org.swift.swiftpm`.

`-clonedSourcePackagesDirPath` and `-packageCachePath` are intentionally
omitted. Their subdirectory values disable Xcode's normal package-resolution
path; `-derivedDataPath` keeps Xcode-managed `SourcePackages` workspace-local.

A `prepare-cache-dirs` prerequisite target creates the redirected directories
before every source-building xcodebuild target. When adding one, include
`prepare-cache-dirs` and prefix the command with `$(XCODEBUILD_ENV)` and
`$(XCODEBUILD_CACHE_FLAGS)`. The shell guard at
`tests/makefile/test_workspace_local_caches.sh` enforces these controls and
checks that the intentionally omitted package flags do not return.

## Test Infrastructure

- **TestModelContainer** (`TransitTests/TestModelContainer.swift`) — Owning in-memory SwiftData fixture with explicit `Schema` and `cloudKitDatabase: .none`. Each initializer centrally retains its container; custom-schema and multi-context tests use `init(schema:configurations:)`.
- Test suites using SwiftData should use `@Suite(.serialized)` trait.
