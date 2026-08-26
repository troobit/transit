# Dashboard Views

## Location
`Transit/Transit/Views/Dashboard/`

## Components

### DashboardView
- Root view, displayed on every launch
- Uses `DashboardLayoutLogic` with a 200pt minimum column width and vertical size class
- All platforms, including iPhone portrait, use width-based geometry; widths at or above 400pt retain the multi-column Kanban board, while narrower layouts use `SingleColumnView`
- Phone landscape caps at 3 columns and defaults scroll to Planning
- `@Query` for allTasks and projects — reactive data from SwiftData
- `selectedProjectIDs: Set<UUID>` is ephemeral (resets on launch)
- `buildFilteredColumns()` is a static method for testability
- Toolbar: filter + add in `.primaryAction` group, gear in `.secondaryAction`
- `TransitTask` extended with `@retroactive Identifiable` for `.sheet(item:)`

### TaskCardView
- Theme-aware material background (ultraThin for universal/dark, thin for light)
- Top-edge accent stripe (2.5pt, project colour) instead of full border
- Subtle border + shadow adapted per theme
- Shows: project name, task name (strikethrough if abandoned), display ID, type badge, comment count badge
- Comment count uses `task.comments?.count` (relationship) — not a CommentService query. No CommentService dependency in this view (T-151).
- Abandoned tasks render at 50% opacity
- `.draggable(task.id.uuidString)` for drag-and-drop
- Reads theme via `@AppStorage("appTheme")` + `@Environment(\.colorScheme)`

### ColumnView
- Frosted glass panel background per theme (rounded corners, 14pt)
- Header with column name + task count, divider below header
- Empty state via `EmptyStateView` when no tasks — gated by `showsEmptyState` (default `true`); `false` while the board-level empty-state overlay is visible (see Empty States below)
- Done/Abandoned column: separator divider before first abandoned task
- `onDrop: ((String) -> Bool)?` callback for drag-and-drop
- `.contentShape(.rect)` required for reliable drop hit-testing (Spacers/ScrollViews don't cover full frame without it)
- `isDropTargeted` state with tint background provides visual feedback during drag hover
- Reads theme via `@AppStorage("appTheme")` + `@Environment(\.colorScheme)`

### BoardBackground
- Radial gradient mesh behind the kanban board
- Universal: vibrant mid-saturation (indigo, pink, teal, purple)
- Light: pastel version with lower opacity
- Dark: deeper/more saturated with higher opacity
- Applied as `.background` on the GeometryReader in DashboardView

### KanbanBoardView
- Horizontal `ScrollView` with `.viewAligned` scroll target behavior
- `.scrollTargetLayout()` on HStack for per-column snap alignment
- Column width = available width / visible count
- `initialScrollTarget` for iPhone landscape (scrolls to Planning)
- Note: `.paging` was removed — it jumps full viewport width and breaks drag-and-drop auto-scroll

### SingleColumnView
- Native segmented control (`Picker(.segmented)`) with short labels and counts
- Default segment: `.inProgress` ("Active")
- ZStack overlay on picker: invisible drop targets per segment enable cross-column drag-and-drop
- Picker has `.allowsHitTesting(false)`; overlay handles both taps and drops
- When drag hovers over a segment, `selectedColumn` switches to preview the target column

### FilterPopoverView
- Lists all projects with color dot, name, checkmark
- Toggle project selection in/out of `selectedProjectIDs`
- Clear button appears when filter is active

## Empty States (board-level vs per-column)

Two kinds of empty state exist, and they MUST be mutually exclusive:

- **Board-level overlay**: `DashboardView` applies `.overlay { DashboardEmptyStateOverlay(kind:) }` to the whole board. `DashboardLogic.emptyStateKind(...)` (pure, T-198) picks `.noTasks` (empty DB), `.search` (search-only, no matches), `.filtered` (filters, no matches), or `.none`.
- **Per-column label**: `ColumnView` renders `EmptyStateView("No tasks in X")` when its task list is empty.

**Invariant (bugfix: spec-column-empty-overlay)**: columns suppress their own empty labels whenever the board overlay is visible. `DashboardLogic.showsColumnEmptyStates(boardEmptyState:)` returns `true` only for `.none`; DashboardView passes the result down through `KanbanBoardView`/`SingleColumnView` to `ColumnView.showsEmptyState`. Regression tests: `DashboardEmptyStateOverlapTests`.

**Root cause of the original bug**: the board overlay centers over the whole board — i.e. directly on top of the middle column (Spec in the 5-column layout), whose own centered "No tasks in Spec" label sat exactly underneath. Every overlay kind implies all columns are empty, so both rendered at once and the two `ContentUnavailableView`s overlapped. Present since the original dashboard commit (`fad8a01`); most visible on a fresh install. Any new full-board overlay must respect the same rule (check what the board center already renders in every layout).

Note: `DashboardView`'s toolbar-button computed properties live in a same-file `extension DashboardView` to keep the struct body under SwiftLint's `type_body_length` (250 lines).

## Column Filtering & Sorting Logic
Implemented in `DashboardView.buildFilteredColumns()`:
1. Filter by selected projects (empty = show all, but exclude nil project)
2. 48-hour cutoff for terminal tasks (nil completionDate treated as just-completed)
3. Sort: done before abandoned, handoff before regular, then by date desc

## Drag-and-Drop
- TaskCardView is `.draggable()` with UUID string
- ColumnView has `.dropDestination(for: String.self)` with `.contentShape(.rect)` for full-frame hit testing
- Drop resolves UUID → task → `DashboardLogic.applyDrop` → `TaskService.updateStatus`
- Same-column drops are no-ops: `DashboardLogic.shouldApplyDrop` compares `task.status.column` to the target column (T-192)
- Done/Abandoned column always assigns `.done` for cross-column drops (never `.abandoned` via drag)
- Handoff statuses (readyForImplementation, readyForReview) are preserved on same-column drops
- SingleColumnView: segmented control segments are drop targets via ZStack overlay
- KanbanBoardView: `.viewAligned` scroll behavior enables column-by-column auto-scroll during drag

## Theming

- `AppTheme` enum in `Models/AppTheme.swift`: `.followSystem`, `.universal`, `.light`, `.dark`
- Stored as `@AppStorage("appTheme")` (raw string value)
- `ResolvedTheme` collapses `.followSystem` to `.light` or `.dark` based on `colorScheme`
- Views read theme via: `(AppTheme(rawValue: appTheme) ?? .followSystem).resolved(with: colorScheme)`
- Theme picker in Settings → Appearance section

## Keyboard Shortcuts (T-36)

- **Cmd+N**: Opens Add Task sheet
  - iOS/iPadOS: `.keyboardShortcut("n", modifiers: .command)` on `addButton` (wrapped in `#if !os(macOS)`)
  - macOS: `NewTaskCommand` (`CommandGroup(replacing: .newItem)`) in `TransitApp.swift`, reads `@FocusedBinding(\.showAddTask)` and `@FocusedValue(\.isTaskSelected)`
- **Bare "t" key**: `.focusable()` + `.onKeyPress("t")` on DashboardView body
  - Guard: `DashboardLogic.shouldHandleNewTaskShortcut(showAddTask:selectedTask:)` — blocks when any sheet is open
  - `.searchable` text field consumes key events when focused, so no extra guard needed
- **FocusedValue wiring**: `FocusedShowAddTask` (private) exposes `Binding<Bool>` for `showAddTask`; `FocusedIsTaskSelected` (private) exposes `Bool` for whether task detail sheet is open. Published via `.focusedValue()` on DashboardView.
- macOS `NewTaskCommand` disabled when: `showAddTask != false` (nil or true) OR `isTaskSelected == true`

### iOS Quick Actions (T-593)
- Quick actions are per-scene, not global. `QuickActionService.pendingSceneSessionIDs` tracks which scenes have pending actions by `UISceneSession.persistentIdentifier`.
- Cold start: `QuickActionAppDelegate.application(_:configurationForConnecting:options:)` passes `connectingSceneSession.persistentIdentifier`
- Warm start: `QuickActionSceneDelegate.windowScene(_:performActionFor:completionHandler:)` passes `windowScene.session.persistentIdentifier`
- `SceneSessionReader` (`Extensions/SceneSessionReader.swift`) bridges UIKit scene identity to SwiftUI via `@Environment(\.sceneSessionID)` using a zero-size `UIViewRepresentable` that reads `view.window?.windowScene?.session.persistentIdentifier` in `didMoveToWindow()`
- DashboardView only consumes actions matching its own scene session ID

### Gotchas
- Always use `.contentShape(.rect)` on views with `.dropDestination` that contain Spacers or ScrollViews
- Avoid `.scrollTargetBehavior(.paging)` with drag-and-drop — use `.viewAligned` instead
- In the narrow segmented fallback, cross-column drag requires the segmented control overlay because no other columns are visible; wide portrait Kanban layouts use normal column drop targets
- macOS window toolbar defaults to opaque background; use `.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)` to make it transparent. iOS inline navigation bars are automatically translucent with Liquid Glass.
- When adding state to services shared across scenes (like `QuickActionService`), always scope by scene session ID for iPadOS multi-window. Avoid global booleans that any scene can race to consume.
