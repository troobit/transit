import Foundation
import Testing
@testable import Transit

/// Regression tests for the Spec-column overlapping-text bug.
///
/// The board-level empty-state overlay (`DashboardEmptyStateOverlay`) is centered
/// over the whole board, which puts it directly on top of the middle column (Spec
/// in the 5-column layout). Every board-overlay case implies all columns are empty,
/// so each column also rendered its own "No tasks in ..." label — producing two
/// `ContentUnavailableView`s drawn on top of each other.
///
/// Invariant: the per-column empty states and the board-level overlay are mutually
/// exclusive — columns must suppress their own empty labels whenever the board
/// overlay is visible (`EmptyStateKind != .none`).
@MainActor
struct DashboardEmptyStateOverlapTests {

    @Test(
        "Column empty states are suppressed whenever the board overlay is visible",
        arguments: [
            DashboardLogic.EmptyStateKind.noTasks,
            .search(text: "query"),
            .filtered
        ]
    )
    func columnEmptyStatesSuppressedWhenBoardOverlayVisible(kind: DashboardLogic.EmptyStateKind) {
        #expect(!DashboardLogic.showsColumnEmptyStates(boardEmptyState: kind))
    }

    @Test("Column empty states show when no board overlay is present")
    func columnEmptyStatesShownWithoutBoardOverlay() {
        #expect(DashboardLogic.showsColumnEmptyStates(boardEmptyState: .none))
    }

    @Test("Initial empty dashboard shows the board overlay, not per-column labels")
    func initialEmptyDashboardShowsOnlyBoardOverlay() {
        // Fresh install: no tasks, no filters — the exact condition observed
        // as overlapping text on the Spec column.
        let kind = DashboardLogic.emptyStateKind(
            hasAnyTask: false,
            columnsAllEmpty: true,
            searchText: "",
            hasOtherFilters: false
        )
        #expect(kind == .noTasks)
        #expect(!DashboardLogic.showsColumnEmptyStates(boardEmptyState: kind))
    }
}
