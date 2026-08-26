// swiftlint:disable file_length
import SwiftData
import SwiftUI

#if os(iOS)
import UIKit
#endif

#if os(iOS)
private func dashboardIsPhoneDevice() -> Bool {
    UIDevice.current.userInterfaceIdiom == .phone
}
#else
private func dashboardIsPhoneDevice() -> Bool { false }
#endif

struct DashboardView: View {
    @Query(sort: \TransitTask.lastStatusChangeDate, order: .reverse) private var allTasks: [TransitTask]
    @Query(sort: \Project.name) private var projects: [Project]
    @State private var selectedProjectIDs: Set<UUID> = []
    @State private var selectedTypes: Set<TaskType> = []
    @State private var selectedMilestones: Set<UUID> = []
    @State private var selectedPriorities: Set<TaskPriority> = []
    @State private var sortOrder: DashboardLogic.ColumnSortOrder = .recent
    @State private var selectedColumn: DashboardColumn = DashboardLayoutLogic.defaultSingleColumn // [req 13.3]
    @State private var selectedTask: TransitTask?
    @State private var showAddTask = false
    @State private var searchText = ""
    @Environment(TaskService.self) private var taskService
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.resolvedTheme) private var resolvedTheme
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    #if os(iOS)
    @Environment(QuickActionService.self) private var quickActionService
    @Environment(\.sceneSessionID) private var sceneSessionID
    #endif

    private var effectiveSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasAnyFilter: Bool {
        hasOtherFilters || !effectiveSearchText.isEmpty
    }

    /// Excludes search text (unlike `hasAnyFilter`) so the empty-state logic can
    /// distinguish the search-only case from the combined-filter case. [T-198]
    private var hasOtherFilters: Bool {
        !selectedProjectIDs.isEmpty
            || !selectedTypes.isEmpty
            || !selectedMilestones.isEmpty
            || !selectedPriorities.isEmpty
    }

    private var filteredColumns: [DashboardColumn: [TransitTask]] {
        DashboardLogic.buildFilteredColumns(
            allTasks: allTasks,
            selectedProjectIDs: selectedProjectIDs,
            selectedTypes: selectedTypes,
            selectedMilestones: selectedMilestones,
            selectedPriorities: selectedPriorities,
            searchText: effectiveSearchText,
            sortOrder: sortOrder
        )
    }

    var body: some View {
        // Compute the filtered columns once and share them with both the board
        // and the empty-state overlay, so buildFilteredColumns runs once per
        // render pass instead of once for each consumer. [T-198]
        let columns = filteredColumns
        // Compute the overlay kind once: the board needs it too, so columns can
        // suppress their own empty labels while the board-level overlay is
        // visible (they would otherwise overlap). [bugfix: spec-column-empty-overlay]
        let emptyStateKind = DashboardLogic.emptyStateKind(
            hasAnyTask: !allTasks.isEmpty,
            columnsAllEmpty: columns.values.allSatisfy(\.isEmpty),
            searchText: effectiveSearchText,
            hasOtherFilters: hasOtherFilters
        )
        let showsColumnEmptyStates = DashboardLogic.showsColumnEmptyStates(
            boardEmptyState: emptyStateKind
        )
        GeometryReader { geometry in
            let layout = DashboardLayoutLogic.layout(
                width: geometry.size.width,
                verticalSizeClass: verticalSizeClass,
                isPhone: dashboardIsPhoneDevice()
            )

            switch layout {
            case .singleColumn:
                SingleColumnView(
                    columns: columns,
                    selectedColumn: $selectedColumn,
                    showsColumnEmptyState: showsColumnEmptyStates,
                    onTaskTap: { handleTaskTap($0) },
                    onDrop: handleDrop
                )
            case let .kanban(visibleCount, initialScrollTarget):
                KanbanBoardView(
                    columns: columns,
                    visibleCount: visibleCount,
                    initialScrollTarget: initialScrollTarget,
                    showsColumnEmptyStates: showsColumnEmptyStates,
                    onTaskTap: { handleTaskTap($0) },
                    onDrop: handleDrop
                )
            }
        }
        .background {
            BoardBackground(theme: resolvedTheme)
        }
        .overlay {
            DashboardEmptyStateOverlay(kind: emptyStateKind)
        }
        .navigationTitle("Transit")
        .searchable(text: $searchText)
        .toolbarTitleDisplayMode(.inline)
        #if os(macOS)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ProjectFilterMenu(
                    projects: projects,
                    selectedProjectIDs: $selectedProjectIDs
                )
                TypeFilterMenu(selectedTypes: $selectedTypes)
                PriorityFilterMenu(selectedPriorities: $selectedPriorities)
                MilestoneFilterMenu(
                    projects: projects,
                    selectedProjectIDs: selectedProjectIDs,
                    selectedMilestones: $selectedMilestones
                )
                sortOrderButton
                clearAllButton
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup(placement: .primaryAction) {
                addButton
                NavigationLink(value: NavigationDestination.report) {
                    Label("Report", systemImage: "chart.bar.doc.horizontal")
                }
                .accessibilityIdentifier("dashboard.reportButton")
            }
            ToolbarSpacer(.fixed)
            ToolbarItem(placement: .primaryAction) {
                #if os(macOS)
                Button {
                    openSettingsWindow()
                } label: {
                    Label("Settings", systemImage: "gear")
                }
                .accessibilityIdentifier("dashboard.settingsButton")
                #else
                NavigationLink(value: NavigationDestination.settings) {
                    Label("Settings", systemImage: "gear")
                }
                .accessibilityIdentifier("dashboard.settingsButton")
                #endif
            }
        }
        #if os(iOS)
        .sheet(item: $selectedTask) { task in
            TaskDetailView(task: task, dismissAll: { selectedTask = nil })
        }
        #endif
        #if os(iOS)
        .sheet(isPresented: $showAddTask) {
            AddTaskSheet()
        }
        #endif
        .focusedValue(\.showAddTask, $showAddTask)
        .focusedValue(\.isTaskSelected, selectedTask != nil)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress("t") {
            guard DashboardLogic.shouldHandleNewTaskShortcut(
                showAddTask: showAddTask, selectedTask: selectedTask
            ) else {
                return .ignored
            }
            handleAddTask()
            return .handled
        }
        .onChange(of: selectedProjectIDs) { _, _ in
            selectedMilestones.removeAll()
        }
        #if os(iOS)
        .onChange(of: quickActionService.pendingSceneSessionIDs, initial: true) { _, _ in
            consumeQuickActionIfPending()
        }
        // Also watch sceneSessionID — on cold start, the session ID resolves
        // after the initial onChange fires, so we need a second trigger.
        .onChange(of: sceneSessionID) { _, _ in
            consumeQuickActionIfPending()
        }
        #endif
    }

    // MARK: - Task Tap

    private func handleTaskTap(_ task: TransitTask) {
        #if os(macOS)
        openWindow(id: "task-detail", value: task.id)
        #else
        selectedTask = task
        #endif
    }

    private func handleAddTask() {
        #if os(macOS)
        openWindow(id: "add-task")
        #else
        showAddTask = true
        #endif
    }

    // MARK: - Drag and Drop

    #if os(macOS)
    private func openSettingsWindow() {
        openWindow(id: "settings")
    }
    #endif

    // MARK: - Quick Actions

    #if os(iOS)
    /// Consumes a pending quick action if one exists for this scene.
    /// Called from two `onChange` handlers to cover both orderings:
    /// the action may arrive before or after the scene session ID resolves.
    private func consumeQuickActionIfPending() {
        guard let sessionID = sceneSessionID,
              quickActionService.hasPendingAction(forSceneSession: sessionID) else { return }
        // Consume before guard so the flag isn't re-evaluated on later view
        // appearances. If a sheet is already open, the action is intentionally dropped.
        quickActionService.consumeNewTask(forSceneSession: sessionID)
        guard DashboardLogic.shouldHandleNewTaskShortcut(
            showAddTask: showAddTask, selectedTask: selectedTask
        ) else { return }
        showAddTask = true
    }
    #endif

    /// Handles a task drop onto a column. [req 7.1-7.5]
    private func handleDrop(column: DashboardColumn, uuidString: String) -> Bool {
        guard let uuid = UUID(uuidString: uuidString),
              let task = allTasks.first(where: { $0.id == uuid }) else {
            return false
        }
        do {
            try DashboardLogic.applyDrop(task: task, to: column, using: taskService)
            return true
        } catch {
            return false
        }
    }
}

// MARK: - Toolbar Buttons

// In an extension (not the struct body) to keep DashboardView under
// SwiftLint's type_body_length limit.
extension DashboardView {

    @ViewBuilder
    private var clearAllButton: some View {
        if hasAnyFilter {
            Button {
                selectedProjectIDs.removeAll()
                selectedTypes.removeAll()
                selectedMilestones.removeAll()
                selectedPriorities.removeAll()
                searchText = ""
            } label: {
                Label("Clear All", systemImage: "xmark.circle.fill")
            }
            .accessibilityIdentifier("dashboard.clearAllFilters")
            .accessibilityLabel("Clear all filters")
        }
    }

    private var sortOrderButton: some View {
        Button {
            sortOrder = sortOrder == .recent ? .organized : .recent
        } label: {
            Label(
                sortOrder == .recent ? "Recent" : "Organized",
                systemImage: sortOrder == .recent ? "clock" : "list.bullet"
            )
        }
        .accessibilityIdentifier("dashboard.sortOrder")
        .accessibilityLabel("Sort order: \(sortOrder == .recent ? "Recent" : "Organized")")
        .accessibilityHint("Toggles between Recent and Organized sort")
    }

    private var addButton: some View {
        Button {
            handleAddTask()
        } label: {
            Label("Add Task", systemImage: "plus")
        }
        .accessibilityIdentifier("dashboard.addButton")
        #if !os(macOS)
        .keyboardShortcut("n", modifiers: .command)
        #endif
    }
}

// MARK: - Empty State Overlay

/// Renders the dashboard's empty-state overlay for a given `EmptyStateKind`. Kept as a
/// separate view (not a `DashboardView` computed property) so it stays decoupled from
/// `DashboardView`'s state. The `.searchable` modifier lives on `DashboardView`'s body,
/// outside this overlay, so the search bar stays visible when the search state shows. [T-198]
private struct DashboardEmptyStateOverlay: View {
    let kind: DashboardLogic.EmptyStateKind

    var body: some View {
        switch kind {
        case .none:
            EmptyView()
        case .noTasks:
            EmptyStateView(message: "No tasks yet. Tap + to create one.")
        case .search(let text):
            ContentUnavailableView.search(text: text)
                .accessibilityIdentifier("dashboard.searchEmptyState")
        case .filtered:
            EmptyStateView(message: "No matching tasks.\nClear filters to see all tasks.")
                .accessibilityIdentifier("dashboard.filterEmptyState")
        }
    }
}

// MARK: - Focused Value Key

private struct FocusedShowAddTask: FocusedValueKey {
    typealias Value = Binding<Bool>
}

private struct FocusedIsTaskSelected: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var showAddTask: Binding<Bool>? {
        get { self[FocusedShowAddTask.self] }
        set { self[FocusedShowAddTask.self] = newValue }
    }

    var isTaskSelected: Bool? {
        get { self[FocusedIsTaskSelected.self] }
        set { self[FocusedIsTaskSelected.self] = newValue }
    }
}

// MARK: - Dashboard Logic (pure, testable)

enum DashboardLogic {

    enum ColumnSortOrder {
        case recent
        case organized
    }

    /// Which empty-state overlay (if any) the dashboard should show. [T-198]
    enum EmptyStateKind: Equatable {
        case none
        case noTasks
        case search(text: String)
        case filtered
    }

    /// Decides which empty state the dashboard shows, from plain value inputs
    /// (no SwiftUI types) so the precedence rules can be unit-tested. [T-198]
    ///
    /// `searchText` is expected to be already trimmed by the caller (the view
    /// passes `effectiveSearchText`); this function treats any non-empty string
    /// as an active search and does not trim.
    ///
    /// Precedence, most specific first:
    /// 1. No tasks at all → `.noTasks` (an empty database wins even with search text)
    /// 2. Some columns have tasks → `.none`
    /// 3. Search text is the only active filter → `.search(text:)`
    /// 4. Search text and/or other filters active → `.filtered`
    /// 5. Otherwise → `.none`
    static func emptyStateKind(
        hasAnyTask: Bool,
        columnsAllEmpty: Bool,
        searchText: String,
        hasOtherFilters: Bool
    ) -> EmptyStateKind {
        guard hasAnyTask else { return .noTasks }
        guard columnsAllEmpty else { return .none }

        let hasSearch = !searchText.isEmpty
        if hasSearch && !hasOtherFilters {
            return .search(text: searchText)
        }
        if hasSearch || hasOtherFilters {
            return .filtered
        }
        return .none
    }

    /// Whether columns should render their own per-column "No tasks in ..." labels.
    ///
    /// The board-level overlay and the per-column labels are mutually exclusive:
    /// every board-overlay case implies all columns are empty, and the overlay is
    /// centered over the whole board — directly on top of the middle (Spec) column's
    /// own centered empty label — so rendering both produces overlapping text.
    /// [bugfix: spec-column-empty-overlay]
    static func showsColumnEmptyStates(boardEmptyState: EmptyStateKind) -> Bool {
        boardEmptyState == .none
    }

    /// Testable column builder: groups tasks by column, applies project, type, milestone,
    /// and text search filters, 48-hour cutoff for terminal tasks, and sorting rules.
    static func buildFilteredColumns(
        allTasks: [TransitTask],
        selectedProjectIDs: Set<UUID>,
        selectedTypes: Set<TaskType> = [],
        selectedMilestones: Set<UUID> = [],
        selectedPriorities: Set<TaskPriority> = [],
        searchText: String = "",
        sortOrder: ColumnSortOrder = .recent,
        now: Date = .now
    ) -> [DashboardColumn: [TransitTask]] {
        let trimmedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let selection = FilterSelection(
            projectIDs: selectedProjectIDs,
            types: selectedTypes,
            milestones: selectedMilestones,
            priorities: selectedPriorities,
            searchText: trimmedSearch
        )

        let filtered = allTasks.filter { matchesFilters(task: $0, selection: selection) }

        var grouped = Dictionary(grouping: filtered) { $0.status.column }

        // Ensure all columns exist (even if empty)
        for column in DashboardColumn.allCases where grouped[column] == nil {
            grouped[column] = []
        }

        return grouped.mapValues { tasks in
            tasks.filter { task in
                if task.status.isTerminal {
                    // Defensive: nil completionDate treated as just-completed [req 5.6]
                    return task.completionDate?.isWithin48Hours(of: now) ?? true
                }
                return true
            }
            .sorted { lhs, rhs in
                // Done before abandoned in terminal column [req 5.5]
                if (lhs.status == .abandoned) != (rhs.status == .abandoned) {
                    return rhs.status == .abandoned
                }
                // Handoff tasks first within their column [req 5.3, 5.4]
                if lhs.status.isHandoff != rhs.status.isHandoff {
                    return lhs.status.isHandoff
                }

                switch sortOrder {
                case .recent:
                    return lhs.lastStatusChangeDate > rhs.lastStatusChangeDate
                case .organized:
                    return compareOrganized(lhs, rhs)
                }
            }
        }
    }

    private static func compareOrganized(_ lhs: TransitTask, _ rhs: TransitTask) -> Bool {
        let lhsProject = lhs.project?.name ?? ""
        let rhsProject = rhs.project?.name ?? ""
        let projectComparison = lhsProject.localizedCaseInsensitiveCompare(rhsProject)
        if projectComparison != .orderedSame { return projectComparison == .orderedAscending }

        let allCases = TaskType.allCases
        let lhsTypeIndex = allCases.firstIndex(of: lhs.type) ?? allCases.count
        let rhsTypeIndex = allCases.firstIndex(of: rhs.type) ?? allCases.count
        if lhsTypeIndex != rhsTypeIndex { return lhsTypeIndex < rhsTypeIndex }

        switch (lhs.permanentDisplayId, rhs.permanentDisplayId) {
        case let (lhsId?, rhsId?) where lhsId != rhsId: return lhsId < rhsId
        case (nil, .some): return false
        case (.some, nil): return true
        default: break
        }

        return lhs.lastStatusChangeDate > rhs.lastStatusChangeDate
    }

    /// The board's active filter selections, bundled so the predicate stays
    /// under SwiftLint's parameter-count limit as filter dimensions grow.
    /// `searchText` is expected to be already trimmed by the caller.
    struct FilterSelection {
        var projectIDs: Set<UUID> = []
        var types: Set<TaskType> = []
        var milestones: Set<UUID> = []
        var priorities: Set<TaskPriority> = []
        var searchText: String = ""
    }

    private static func matchesFilters(task: TransitTask, selection: FilterSelection) -> Bool {
        guard task.project != nil else { return false }

        if !selection.projectIDs.isEmpty {
            guard let projectId = task.project?.id,
                  selection.projectIDs.contains(projectId) else { return false }
        }

        if !selection.types.isEmpty {
            guard selection.types.contains(task.type) else { return false }
        }

        // Computed accessor (not priorityRawValue) so legacy tasks read as
        // medium and match a `[.medium]` filter. [req 1.4, 3.2]
        if !selection.priorities.isEmpty {
            guard selection.priorities.contains(task.priority) else { return false }
        }

        // In-memory milestone filter (can't use #Predicate for optional relationships)
        if !selection.milestones.isEmpty {
            guard let milestoneId = task.milestone?.id,
                  selection.milestones.contains(milestoneId) else { return false }
        }

        guard matchesSearch(task: task, searchText: selection.searchText) else { return false }

        return true
    }

    /// Matches a task against the search text (name, description, display ID).
    /// An empty search matches everything. Extracted from `matchesFilters` to
    /// keep that function under SwiftLint's cyclomatic-complexity limit.
    private static func matchesSearch(task: TransitTask, searchText: String) -> Bool {
        guard !searchText.isEmpty else { return true }
        let nameMatch = task.name.localizedCaseInsensitiveContains(searchText)
        let descMatch = task.taskDescription?.localizedCaseInsensitiveContains(searchText) ?? false
        let displayIdMatch = task.displayID.formatted.localizedCaseInsensitiveContains(searchText)
        return nameMatch || descMatch || displayIdMatch
    }

    /// Whether the bare "t" key shortcut should open the Add Task sheet.
    /// Returns `true` only when no sheet is currently presented.
    static func shouldHandleNewTaskShortcut(
        showAddTask: Bool,
        selectedTask: TransitTask?
    ) -> Bool {
        !showAddTask && selectedTask == nil
    }

    /// Whether a drag-drop onto `column` should actually change the task's status.
    /// Returns `false` when the task is already in the target column, preventing
    /// same-column drops from mutating status or timestamps. [T-192]
    static func shouldApplyDrop(task: TransitTask, to column: DashboardColumn) -> Bool {
        task.status.column != column
    }

    /// Applies a drag-drop status change via the task service.
    /// No-op when the task is already in the target column — this prevents
    /// abandoned tasks from flipping to done and avoids resetting timestamps
    /// on same-column drops. [T-192]
    @MainActor
    static func applyDrop(
        task: TransitTask,
        to column: DashboardColumn,
        using service: TaskService
    ) throws {
        guard shouldApplyDrop(task: task, to: column) else { return }
        try service.updateStatus(task: task, to: column.primaryStatus)
    }
}
