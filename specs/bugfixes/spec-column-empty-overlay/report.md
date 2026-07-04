# Bugfix Report: Spec Column Empty-State Overlay

**Date:** 2026-07-05
**Status:** Fixed (pending human visual verification)
**Ticket:** none (reported directly by the user)

## Description of the Issue

On the initial dashboard (fresh/empty database), the Spec column shows two pieces
of text drawn on top of each other. The overlap disappears as soon as a card is
added anywhere on the board.

**Reproduction steps:**
1. Launch the app with an empty database (no tasks)
2. Look at the Spec column in the 5-column layout
3. Observe "No tasks in Spec" and "No tasks yet. Tap + to create one." rendered on top of each other

**Impact:** Visual only — unreadable overlapping text on first launch and whenever
a board-level empty state (no tasks, no search matches, no filter matches) is
shown. No data or behavior is affected.

## Investigation Summary

- **Symptoms examined:** overlapping text centered on the Spec column, only while the board is empty
- **Code inspected:** `DashboardView.swift` (empty-state overlay, `DashboardLogic.emptyStateKind`), `ColumnView.swift`, `KanbanBoardView.swift`, `SingleColumnView.swift`, commit `6f8a600` (T-198 dashboard search empty state, PR #171)
- **Hypotheses tested:**
  - *Handoff-section header overlapped by the T-198 empty state* — rejected. There is no handoff section header: handoff tasks ("Ready for Implementation"/"Ready for Review") are ordinary cards sorted to the top with a badge in `TaskCardView`; nothing extra renders in an empty column besides the column header and the per-column empty label.
  - *Board-level overlay collides with the per-column empty label* — confirmed (see below).
  - `git log -S` shows both texts date from the original dashboard commit `fad8a01` — the overlap predates T-198; T-198 restructured the overlay (`DashboardEmptyStateOverlay`) but preserved the colliding behavior and added a third overlay kind (`.search`) with the same collision.

## Discovered Root Cause

Two views draw the same screen region when the board is empty:

1. **Board-level overlay** — `DashboardView` applies `.overlay { DashboardEmptyStateOverlay(kind:) }`
   to the whole board `GeometryReader`. SwiftUI overlays center their content by
   default, which places the overlay text at the horizontal center of the board —
   directly on top of the **middle column of the 5-column layout, which is Spec**
   (Idea | Planning | Spec | In Progress | Done/Abandoned).
2. **Per-column empty label** — `ColumnView` renders its own centered
   `EmptyStateView("No tasks in \(column.displayName)")` whenever its task list is empty.

Every board-overlay case (`.noTasks`, `.search`, `.filtered`) implies *all* columns
are empty, so whenever the overlay is visible, every column also renders its own
empty label — and the Spec column's label sits exactly under the overlay. On the
initial dashboard the collision is `"No tasks in Spec"` + `"No tasks yet. Tap + to
create one."` (both `ContentUnavailableView`s with a tray icon). Adding a card
resolves it because the overlay kind becomes `.none` and the target column gains a card.

**Defect type:** Layout collision — two mutually redundant empty states rendered simultaneously

**Why it occurred:** the per-column empty state and the board-level overlay were
added together in `fad8a01` without a rule making them mutually exclusive. The
overlap is only conspicuous on the middle column, so it went unnoticed until now.

## Resolution for the Issue

**Invariant:** the board-level empty-state overlay and the per-column empty labels
are mutually exclusive. Columns must suppress their own empty labels whenever the
board overlay is visible (`EmptyStateKind != .none`).

**Changes made:**
- `DashboardView.swift` — new pure predicate `DashboardLogic.showsColumnEmptyStates(boardEmptyState:)` (`true` only for `.none`); `body` computes `emptyStateKind` once and passes the predicate result down to both board layouts; toolbar-button properties moved to a same-file extension to stay under SwiftLint's `type_body_length`
- `ColumnView.swift` — new `showsEmptyState` property (default `true`); the per-column `EmptyStateView` renders only when it is `true` (spacers kept so drop-target layout is unchanged)
- `KanbanBoardView.swift` / `SingleColumnView.swift` — plumb the flag through to `ColumnView`

**Approach rationale:** when the whole board is empty, the board-level message is
the useful one ("No tasks yet. Tap + to create one." / search / filter guidance);
five redundant "No tasks in X" labels add nothing. Suppression is decided by a
pure `DashboardLogic` function so the invariant is unit-testable, matching the
T-198 pattern. Fix is additive with defaulted properties, so no other call sites change.

**Alternatives considered:**
- **Suppress the board overlay instead and keep per-column labels** — loses the actionable first-launch message and the T-198 search empty state; rejected.
- **Reposition the overlay (e.g. top-aligned) so it misses the column label** — still visually cluttered, fragile against column-count changes; rejected.

## Regression Test

**Test file:** `Transit/TransitTests/DashboardEmptyStateOverlapTests.swift`
**Test names:**
- `columnEmptyStatesSuppressedWhenBoardOverlayVisible(kind:)` (parameterized over `.noTasks`, `.search`, `.filtered`)
- `columnEmptyStatesShownWithoutBoardOverlay`
- `initialEmptyDashboardShowsOnlyBoardOverlay`

**What it verifies:** `DashboardLogic.showsColumnEmptyStates(boardEmptyState:)` is
`false` for every visible overlay kind and `true` only for `.none`, and that the
exact reported condition (empty database, no filters) yields `.noTasks` with
column empty states suppressed. Confirmed failing (missing predicate) before the
fix, passing after.

**Run command:** `make test-quick`

## Affected Files

| File | Change |
|------|--------|
| `Transit/Transit/Views/Dashboard/DashboardView.swift` | Compute `emptyStateKind` once; add `DashboardLogic.showsColumnEmptyStates`; pass suppression flag to board layouts; move toolbar buttons to extension (lint) |
| `Transit/Transit/Views/Dashboard/ColumnView.swift` | Add `showsEmptyState` (default `true`) gating the per-column empty label |
| `Transit/Transit/Views/Dashboard/KanbanBoardView.swift` | Plumb `showsColumnEmptyStates` to `ColumnView` |
| `Transit/Transit/Views/Dashboard/SingleColumnView.swift` | Plumb `showsColumnEmptyState` to `ColumnView` |
| `Transit/TransitTests/DashboardEmptyStateOverlapTests.swift` | New regression tests for the mutual-exclusion invariant |

## Verification

**Automated:**
- [x] Regression tests pass
- [x] Full quick test suite passes (`make test-quick`)
- [x] macOS build passes (`make build-macos`)
- [x] Linter passes (`make lint`, 0 violations)

**Human (STOP — required before considering this closed):**
- [ ] Final visual verification must be done by a human on the running app.
  Launch the app with an empty database (empty Spec column, no tasks anywhere):
  the board should show only the single centered "No tasks yet. Tap + to create
  one." message — **no** "No tasks in Spec" (or any other column label)
  underneath it, no overlapping text anywhere. Then add a card: the message
  disappears, the card appears, and the remaining empty columns show their
  normal "No tasks in ..." labels again. Also worth a glance: search for a
  nonsense term with tasks present — the "No results" search state should
  appear without column labels behind it.

## Prevention

**Recommendations to avoid similar bugs:**
- Treat board-level and per-column empty states as mutually exclusive; any new overlay kind added to `DashboardLogic.EmptyStateKind` is covered automatically because suppression is keyed off `!= .none`, but new *independent* overlays must respect the same rule.
- When adding a full-board `.overlay`, check what the centered region already renders in every layout (5-column, 3-column landscape, single-column).

## Related

- T-198 / PR #171 (`6f8a600`): restructured the overlay into `DashboardEmptyStateOverlay` and added the `.search` kind — preserved (did not introduce) the collision
- `fad8a01`: original dashboard commit where both empty states were introduced
