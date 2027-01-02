import EmbeddedSwiftUtilities

/// Pure WASM-safe confirmation prompt and button-state helpers shared by
/// `UsersHydration` and host unit tests.
internal enum UsersBulkActionState {
  static func buttonsDisabled(inFlight: Bool, hasSelection: Bool, hasValidBaseURL: Bool) -> Bool {
    inFlight || !hasSelection || !hasValidBaseURL
  }
}

internal enum UsersBulkActionPrompt {
  static func confirmation(
    actionLabel: String,
    selectedCount: Int,
    singleRowLabel: String?
  ) -> String {
    if selectedCount == 1 {
      if let singleRowLabel {
        let trimmed = stringTrim(singleRowLabel)
        if !stringIsEmpty(trimmed) {
          return stringJoin([actionLabel, " user @", trimmed, "?"], separator: "")
        }
      }
      return stringJoin([actionLabel, " 1 selected user?"], separator: "")
    }
    return stringJoin([actionLabel, " ", intToString(selectedCount), " selected users?"], separator: "")
  }
}

/// Pure WASM-safe partial-completion tracker for sequential bulk user moderation
/// shared by `UsersHydration` and host unit tests.
internal struct UsersBulkModerationProgress: Sendable {
  let targetIDs: [String]
  private(set) var succeededIDs: [String] = []
  private(set) var nextIndex: Int = 0

  init(targetIDs: [String]) {
    var deduplicated: [String] = []
    deduplicated.reserveCapacity(targetIDs.count)
    for id in targetIDs {
      if !deduplicated.contains(where: { stringEquals($0, id) }) {
        deduplicated.append(id)
      }
    }
    self.targetIDs = deduplicated
  }

  var currentTargetID: String? {
    guard nextIndex < targetIDs.count else { return nil }
    return targetIDs[nextIndex]
  }

  var completedCount: Int {
    succeededIDs.count
  }

  var remainingIDs: [String] {
    var remaining: [String] = []
    for id in targetIDs {
      if !succeededIDs.contains(where: { stringEquals($0, id) }) {
        remaining.append(id)
      }
    }
    return remaining
  }

  mutating func recordSuccess(for targetID: String) {
    if !succeededIDs.contains(where: { stringEquals($0, targetID) }) {
      succeededIDs.append(targetID)
    }
    if nextIndex < targetIDs.count && stringEquals(targetIDs[nextIndex], targetID) {
      nextIndex += 1
    }
  }

  static func displayStatus(outcomeStatus: String?, action: String) -> String? {
    if let outcomeStatus {
      let lowered = stringLowercased(stringTrim(outcomeStatus))
      if stringEquals(lowered, "suspended") { return "Suspended" }
      if stringEquals(lowered, "banned") { return "Banned" }
      if stringEquals(lowered, "unsuspended") || stringEquals(lowered, "active") { return "Active" }
      if stringEquals(lowered, "inactive") { return "Inactive" }
      if stringEquals(lowered, "deleted") { return "Deleted" }
      return nil
    }
    let loweredAction = stringLowercased(stringTrim(action))
    if stringEquals(loweredAction, "suspend") { return "Suspended" }
    if stringEquals(loweredAction, "ban") { return "Banned" }
    if stringEquals(loweredAction, "unsuspend") { return "Active" }
    return nil
  }

  static func displayRole(outcomeRole: String?) -> String? {
    guard let outcomeRole else { return nil }
    let trimmed = stringTrim(outcomeRole)
    guard !stringIsEmpty(trimmed) else { return nil }
    let lowered = stringLowercased(trimmed)
    if stringEquals(lowered, "admin") { return "Admin" }
    if stringEquals(lowered, "contributor") { return "Contributor" }
    return stringCapitalized(lowered)
  }
}

#if SERVER
  import CSSBuilder
  import DesignTokens
  import DOMBuilder
  import HTMLBuilder
  import WebComponents
  import WebTypes

  /// One user row for ``UsersView``.
  public struct UserRow: Sendable {
    /// User id.
    public let id: String
    /// Username.
    public let username: String
    /// Optional email.
    public let email: String?
    /// Role label (e.g. `"Admin"`).
    public let role: String
    /// Status label (e.g. `"Active"`).
    public let status: String
    /// Whether MFA is enabled for the user.
    public let mfaEnabled: Bool
    /// Formatted join date for display.
    public let joinedDate: String

    /// Creates a user row.
    public init(
      id: String,
      username: String,
      email: String? = nil,
      role: String = "User",
      status: String = "Active",
      mfaEnabled: Bool = false,
      joinedDate: String = "—"
    ) {
      self.id = id
      self.username = username
      self.email = email
      self.role = role
      self.status = status
      self.mfaEnabled = mfaEnabled
      self.joinedDate = joinedDate
    }
  }

  /// Aggregate counts shown above ``UsersView``.
  public struct UserStats: Sendable {
    /// Total users.
    public let total: Int
    /// Admin-role count.
    public let admins: Int
    /// Active users count.
    public let active: Int

    /// Creates user stats.
    public init(total: Int, admins: Int = 0, active: Int = 0) {
      self.total = total
      self.admins = admins
      self.active = active
    }
  }

  /// Presentation options for ``UsersView``.
  public struct UsersViewConfig: Sendable {
    /// Page title.
    public let title: String
    /// Supporting subtitle.
    public let subtitle: String
    /// Base URL for user management routes.
    public let baseURL: String
    /// Whether to show the MFA column.
    public let showMFAColumn: Bool
    /// Bulk action buttons bound to table selection.
    public let bulkActions: [BulkAction]

    /// One bulk action button definition.
    public struct BulkAction: Sendable {
      /// Button label.
      public let label: String
      /// CSS class used by hydration to find the button.
      public let cssClass: String
      /// Route action segment posted to `\(baseURL)/\(id)/\(action)` (e.g. `"suspend"`, `"ban"`).
      public let action: String

      /// Creates a bulk action.
      public init(label: String, cssClass: String, action: String) {
        self.label = label
        self.cssClass = cssClass
        self.action = action
      }
    }

    /// Creates users view configuration.
    public init(
      title: String = "Users",
      subtitle: String = "Manage user accounts, roles, and security.",
      baseURL: String? = nil,
      showMFAColumn: Bool = true,
      bulkActions: [BulkAction] = [
        BulkAction(label: "Suspend", cssClass: "bulk-suspend-btn", action: "suspend"),
        BulkAction(label: "Ban", cssClass: "bulk-ban-btn", action: "ban"),
      ]
    ) {
      self.title = title
      self.subtitle = subtitle
      self.baseURL = AdminPathEncoding.normalizedBaseURL(baseURL ?? Configuration.shared.route("users"))
      self.showMFAColumn = showMFAColumn
      self.bulkActions = bulkActions
    }
  }

  /// User management table with stats header and bulk actions.
  ///
  /// Pair with `UsersHydration` on the WASM client for selection-driven buttons.
  public struct UsersView: HTMLContent {
    let users: [UserRow]
    let stats: UserStats
    let config: UsersViewConfig
    let currentPage: Int
    let totalPages: Int

    /// - Parameters:
    ///   - users: Current page of users.
    ///   - stats: Header stats; defaults are derived from `users` when omitted.
    ///   - config: Titles, URLs, and bulk actions.
    ///   - currentPage: 1-based page index.
    ///   - totalPages: Total number of pages.
    public init(
      users: [UserRow],
      stats: UserStats? = nil,
      config: UsersViewConfig = UsersViewConfig(),
      currentPage: Int = 1,
      totalPages: Int = 1
    ) {
      self.users = users
      self.stats =
        stats
        ?? UserStats(
          total: users.count,
          admins: users.filter { $0.role.lowercased() == "admin" }.count,
          active: users.filter { $0.status.lowercased() == "active" }.count
        )
      self.config = config
      let normalizedTotalPages = max(1, totalPages)
      self.totalPages = normalizedTotalPages
      self.currentPage = min(max(1, currentPage), normalizedTotalPages)
    }

    public func build() -> DOM.Node {
      let canBuildDetailURL = !config.baseURL.isEmpty
      let resolvedIDs = users.map { AdminTableIdentity.validRowID($0.id) }
      let hasActionableUsers = resolvedIDs.contains { $0 != nil }
      let canRunBulkActions = canBuildDetailURL && hasActionableUsers && !config.bulkActions.isEmpty

      let tableNode = TableView(
        captionContent: config.title,
        hideCaption: true,
        columns: buildColumns(),
        data: zip(users, resolvedIDs).map { u, validID in
          let detailURL: String? =
            if let validID, canBuildDetailURL {
              AdminPathEncoding.join(config.baseURL, [AdminPathEncoding.segment(validID)])
            } else {
              nil
            }
          let trimmedUsername = stringTrim(u.username)
          let selectionIdentity = !trimmedUsername.isEmpty ? trimmedUsername : (validID ?? "")
          let selectionLabel: String? =
            selectionIdentity.isEmpty ? nil : "Select user \(selectionIdentity)"
          var rowDataAttributes: [TableView.AttributePair] = [
            TableView.AttributePair("row-label", trimmedUsername)
          ]
          if validID == nil {
            rowDataAttributes.append(TableView.AttributePair("row-actionable", "false"))
          }
          return TableView.Row(
            id: validID ?? "",
            cells: buildCells(for: u),
            url: detailURL,
            dataAttributes: rowDataAttributes,
            selectionLabel: selectionLabel
          )
        },
        selectionMode: canRunBulkActions ? TableView.SelectionMode.multiple : nil,
        class: "users-table"
      ) {
        // Bulk action buttons
        if canRunBulkActions {
          div {
            for action in config.bulkActions {
              ButtonView(
                label: action.label,
                buttonColor: .gray,
                weight: .subtle,
                size: .large,
                disabled: true,
                class: action.cssClass,
                data: [("action", action.action), ("label", action.label)]
              )
            }
          }
          .class("users-actions")
        }
      } thead: {
      } tbody: {
      } tfoot: {
      } footer: {
        // Pagination
        if totalPages > 1 && canBuildDetailURL {
          PaginationView(
            currentPage: currentPage,
            totalPages: totalPages,
            previousUrl: currentPage > 1 ? "\(config.baseURL)?page=\(currentPage - 1)" : nil,
            nextUrl: currentPage < totalPages ? "\(config.baseURL)?page=\(currentPage + 1)" : nil,
            class: "users-pagination"
          )
        }
      } emptyState: {
        div { "No users found" }
          .class("users-empty-title")
        div { "Users will appear here when accounts are created." }
          .class("users-empty-description")
      }
      .build()
      AdminTableIdentity.stripUnactionableRowControls(in: tableNode)

      return section {
        // Header
        header {
          h1 { config.title }
            .class("users-title")

          p { config.subtitle }
            .class("users-subtitle")
        }
        .class("users-header")

        // Stats row
        div {
          renderStatBadge("Total", stats.total)
          renderStatBadge("Admins", stats.admins)
          renderStatBadge("Active", stats.active)
        }
        .class("users-stats")

        if canRunBulkActions {
          div {
            AlertView(color: .red, allowUserDismiss: false, class: "users-error-alert") {
              span {}
                .class("users-error-text")
            }
          }
          .class("users-error")
          .addingBooleanAttribute("hidden", true)
        }

        // Users table with row selection
        tableNode

        if canRunBulkActions {
          DialogView(
            title: "Confirm user action?",
            primaryAction: .init(label: "Confirm", color: .red),
            defaultAction: .cancel,
            class: "users-action-dialog"
          ) {
            p { "This change takes effect immediately." }
              .class("users-action-note")
          }
        }
      }
      .class("users-view")
      .data("base-url", config.baseURL)
      .style {
        selector("&") {
          display(.flex)
          flexDirection(.column)
          gap(spacing32)
        }
        descendant(".users-header") {
          display(.flex)
          flexDirection(.column)
          gap(spacing8)
          paddingBottom(spacing32)
          borderBottom(borderWidthBase, .solid, borderColorSubtle)
        }
        descendant(".users-title") {
          fontFamily(typographyFontSans)
          fontSize(fontSizeXXXLarge28)
          color(colorBase)
          margin(0)
        }
        descendant(".users-subtitle") {
          fontFamily(typographyFontSans)
          fontSize(fontSizeMedium16)
          color(colorSubtle)
          margin(0)
        }
        descendant(".users-stats") {
          display(.grid)
          gridTemplateColumns("repeat(auto-fit, minmax(min(100%, 112px), 1fr))")
          gap(spacing16)
          minInlineSize(0)
        }
        descendant(".users-actions") {
          display(.flex)
          gap(spacing8)
          justifyContent(.flexEnd)
          width(perc(100))
        }
        descendant(".users-pagination") {
          display(.flex)
          justifyContent(.center)
          paddingTop(spacing16)
        }
        descendant(".users-pagination-label") {
          fontSize(fontSizeMedium16)
          color(colorSubtle)
        }
        descendant(".users-empty-title") {
          fontSize(fontSizeLarge18)
          fontWeight(fontWeightNormal)
        }
        descendant(".users-empty-description") { color(colorSubtle) }
        descendant(".users-stat") {
          minInlineSize(0)
          padding(spacing16)
          backgroundColor(backgroundColorBase)
          border(borderWidthBase, .solid, borderColorSubtle)
          borderRadius(borderRadiusBase)
        }
        descendant(".users-stat-label") {
          fontSize(fontSizeMedium16)
          color(colorSubtle)
          textTransform(.uppercase)
          letterSpacing(px(0.5))
          fontWeight(fontWeightSemiBold)
        }
        descendant(".users-stat-value") {
          fontSize(fontSizeMedium16)
          color(colorBase)
          fontFamily(typographyFontSans)
          fontWeight(fontWeightNormal)
        }
        descendant(".users-table .table-row-link") { cursor(.pointer) }
        descendant(".users-error[hidden]") { display(.none) }
        descendant(".users-action-note") {
          margin(0)
          fontFamily(typographyFontSans)
          fontSize(fontSizeMedium16)
          lineHeight(lineHeightSmall22)
          color(colorBase)
        }
      }
    }

    private func buildColumns() -> [TableView.Column] {
      var columns = [
        TableView.Column(id: "user", label: "User", sortable: false),
        TableView.Column(id: "role", label: "Role", sortable: false),
        TableView.Column(id: "status", label: "Status", sortable: false),
      ]
      if config.showMFAColumn {
        columns.append(TableView.Column(id: "mfa", label: "MFA", sortable: false))
      }
      columns.append(TableView.Column(id: "joined", label: "Joined", sortable: false))
      return columns
    }

    private func buildCells(for user: UserRow) -> [String: String] {
      var cells: [String: String] = [
        "user": user.username,
        "role": user.role,
        "status": user.status,
        "joined": user.joinedDate,
      ]
      if config.showMFAColumn {
        cells["mfa"] = user.mfaEnabled ? "Enabled" : "Disabled"
      }
      return cells
    }

    @HTMLBuilder
    private func renderStatBadge(_ label: String, _ value: Int) -> [DOM.Node] {
      div {
        span { label }
          .class("users-stat-label")
        div { formatNumberWithCommas(value) }
          .class("users-stat-value")
      }
      .class("users-stat")
    }
  }
#endif

#if CLIENT
  import DOMBuilder
  import HTMLBuilder
  import WebAPIs
  import WebComponents
  import WebTypes

  private final class UsersInstance: @unchecked Sendable {
    private struct SelectedUser {
      let id: String
      let label: String
    }

    let root: DOM.Element
    private let tableEl: DOM.Element
    private var actionButtons: [DOM.Element] = []
    private var dialog: DOM.Element?
    private var errorContainer: DOM.Element?
    private var errorText: DOM.Element?
    private var baseURL: String = ""
    private var inFlight: Bool = false
    private var pendingAction: String = ""
    private var pendingLabel: String = ""
    private var operationGate = AdminOperationGate()

    init(root: DOM.Element, tableEl: DOM.Element) {
      self.root = root
      self.tableEl = tableEl
      self.baseURL = AdminPathEncoding.normalizedBaseURL(root.getAttribute(data("base-url")) ?? "")
      self.dialog = root.querySelector(".users-action-dialog")
      self.errorContainer = root.querySelector(".users-error")
      self.errorText = root.querySelector(".users-error-text")

      // Find all bulk action buttons and bind click handlers
      let buttons = root.querySelectorAll(".users-actions button")
      actionButtons = buttons
      for button in buttons {
        let action = button.getAttribute(data("action")) ?? ""
        let label = button.getAttribute(data("label")) ?? action
        guard !stringIsEmpty(action) else { continue }
        _ = button.addEventListener(.click) { [self] (_: Event) in
          self.openBulkActionDialog(action: action, label: label, opener: button)
        }
      }

      if let dialog {
        _ = dialog.addEventListener("dialog-default") { [self] _ in
          self.pendingAction = ""
          self.pendingLabel = ""
          DialogView.close(dialog)
        }
        _ = dialog.addEventListener("dialog-primary") { [self] _ in
          self.confirmBulkAction(dialog: dialog)
        }
      }

      // Listen for selection changes from TableView
      _ = tableEl.addEventListener("table-selection-change") { [self] (_: Event) in
        self.updateButtonStates()
      }

      // Whole-row pointer convenience when TableHydration hasn't already bound `tr[data-url]`.
      // Actionable rows carry an encoded `data-url` and a native first-cell link; keyless rows do not.
      let rows = tableEl.querySelectorAll("tr.table-row[data-url]:not([data-url=''])")
      for row in rows {
        guard !stringEquals(row.getAttribute(data("table-row-bound")) ?? "", "true"),
          !stringEquals(row.getAttribute(data("row-actionable")) ?? "", "false")
        else {
          continue
        }
        row.setAttribute(data("table-row-bound"), "true")
        _ = row.addEventListener(.click) { (event: Event) in
          if event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey
            || event.button != 0
          {
            return
          }
          if let target = event.target,
            target.closest(
              "a, button, input, label, select, textarea, summary, [role='button'], [role='link'], .tooltip-trigger, .table-selection-container"
            ) != nil
          {
            return
          }
          if let url = row.getAttribute(data("url")), !stringIsEmpty(url), LinkView.isSafeURL(url) {
            window.location.href = url
          }
        }
      }

      updateButtonStates()
    }

    func invalidateOperations() {
      operationGate.invalidate()
    }

    func handlePageshow() {
      operationGate.invalidate()
      inFlight = false
      pendingAction = ""
      pendingLabel = ""
      clearError()
      syncSelectAllCheckbox()
      updateButtonStates()
    }

    private func showError(_ message: String) {
      if let errorText {
        errorText.textContent = message
      }
      errorContainer?.removeAttribute("hidden")
    }

    private func clearError() {
      if let errorText {
        errorText.textContent = ""
      }
      _ = errorContainer?.setAttribute("hidden", "hidden")
    }

    private func selectedUsers() -> [SelectedUser] {
      let checkboxes = tableEl.querySelectorAll("input[name='row-selection']")
      return checkboxes.compactMap { checkbox in
        guard let input = checkbox as? HTML.HTMLInputElement, input.checked else {
          return nil
        }
        let row = input.closest("tr")
        if let row,
          stringEquals(row.getAttribute(data("row-actionable")) ?? "", "false")
        {
          return nil
        }
        let value = input.value
        guard AdminDeletePayload.isValidID(value) else { return nil }
        let rowLabel = stringTrim(row?.getAttribute(data("row-label")) ?? "")
        return SelectedUser(id: value, label: rowLabel)
      }
    }

    private func openBulkActionDialog(action: String, label: String, opener: DOM.Element) {
      guard !inFlight, !stringIsEmpty(baseURL), let dialog else { return }
      let selected = selectedUsers()
      guard !selected.isEmpty else { return }
      clearError()
      pendingAction = action
      pendingLabel = label
      let prompt = UsersBulkActionPrompt.confirmation(
        actionLabel: label,
        selectedCount: selected.count,
        singleRowLabel: selected.first?.label
      )
      if let titleEl = dialog.querySelector(".dialog-header-title") {
        titleEl.textContent = prompt
      }
      _ = dialog.setAttribute("aria-label", prompt)
      if let primaryLabel = dialog.querySelector(".dialog-primary-button .button-label")
        ?? dialog.querySelector(".dialog-primary-button button")
      {
        primaryLabel.textContent = label
      }
      DialogView.showModal(dialog, opener: opener)
    }

    private func confirmBulkAction(dialog: DOM.Element) {
      guard !inFlight, !stringIsEmpty(baseURL), !stringIsEmpty(pendingAction) else {
        DialogView.close(dialog)
        return
      }
      let selected = selectedUsers()
      guard !selected.isEmpty else {
        pendingAction = ""
        pendingLabel = ""
        DialogView.close(dialog)
        return
      }
      let action = pendingAction
      let label = pendingLabel
      pendingAction = ""
      pendingLabel = ""
      inFlight = true
      let generation = operationGate.begin()
      updateButtonStates()
      DialogView.close(dialog)
      let progress = UsersBulkModerationProgress(targetIDs: selected.map { $0.id })
      runBulkAction(progress: progress, action: action, label: label, generation: generation)
    }

    private func runBulkAction(
      progress: UsersBulkModerationProgress,
      action: String,
      label: String,
      generation: Int
    ) {
      guard !stringIsEmpty(baseURL) else {
        if operationGate.isCurrent(generation, isConnected: root.isConnected) {
          inFlight = false
          syncSelectAllCheckbox()
          updateButtonStates()
        }
        return
      }
      guard let targetID = progress.currentTargetID else {
        if operationGate.isCurrent(generation, isConnected: root.isConnected) {
          window.location.reload()
        }
        return
      }
      let url = AdminPathEncoding.join(
        baseURL,
        [AdminPathEncoding.segment(targetID), AdminPathEncoding.segment(action)]
      )
      let options = RequestInit(
        method: "POST",
        headers: [
          ("Accept", "application/json"),
          ("X-Requested-With", "fetch"),
        ]
      )
      window.fetch(url, options) { [self] response in
        if let outcome = AdminFetchResponseCheck.parseModerationSuccess(
          status: response.status,
          body: response.text,
          contentType: response.contentType,
          redirected: response.redirected
        ) {
          var nextProgress = progress
          nextProgress.recordSuccess(for: targetID)
          if self.operationGate.isCurrent(generation, isConnected: self.root.isConnected) {
            self.reconcileSucceededRow(userID: targetID, outcome: outcome, action: action)
          }
          self.runBulkAction(
            progress: nextProgress, action: action, label: label, generation: generation
          )
        } else {
          guard self.operationGate.isCurrent(generation, isConnected: self.root.isConnected) else {
            return
          }
          self.inFlight = false
          self.syncSelectAllCheckbox()
          self.updateButtonStates()
          self.showError(
            AdminFetchErrorMessage.userModeration(
              label: label,
              status: response.status,
              completedCount: progress.completedCount
            )
          )
        }
      }
    }

    private func reconcileSucceededRow(
      userID: String,
      outcome: AdminFetchResponseCheck.ModerationOutcome,
      action: String
    ) {
      let checkboxes = tableEl.querySelectorAll("input[name='row-selection']")
      for checkbox in checkboxes {
        guard let input = checkbox as? HTML.HTMLInputElement,
          stringEquals(input.value, userID)
        else { continue }
        if input.checked {
          input.checked = false
          input.dispatchEvent(CustomEvent(type: "change", detail: "", bubbles: true))
        }
        if let row = input.closest("tr") {
          row.classList.remove("table-row-selected")
          if let newStatus = UsersBulkModerationProgress.displayStatus(
            outcomeStatus: outcome.status,
            action: action
          ) {
            updateCell(in: row, columnID: "status", text: newStatus)
          }
          if let newRole = UsersBulkModerationProgress.displayRole(outcomeRole: outcome.role) {
            updateCell(in: row, columnID: "role", text: newRole)
          }
        }
      }
      syncSelectAllCheckbox()
    }

    private func columnIndex(for columnID: String) -> Int? {
      let headers = tableEl.querySelectorAll("thead th")
      for (index, header) in headers.enumerated() {
        if let id = header.getAttribute(data("table-column-id")), stringEquals(id, columnID) {
          return index
        }
      }
      return nil
    }

    private func updateCell(in row: DOM.Element, columnID: String, text: String) {
      guard let index = columnIndex(for: columnID) else { return }
      let cells = row.querySelectorAll(":scope > td, :scope > th")
      guard index < cells.count else { return }
      let cell = cells[index]
      _ = cell.setAttribute("title", text)
      if let content = cell.querySelector(".table-cell-content") {
        content.textContent = text
      } else {
        cell.textContent = text
      }
    }

    private func syncSelectAllCheckbox() {
      guard let selectAllEl = tableEl.querySelector("input[name='select-all']"),
        let selectAll = selectAllEl as? HTML.HTMLInputElement
      else { return }
      let checkboxes = tableEl.querySelectorAll("input[name='row-selection']")
      var totalCount = 0
      var checkedCount = 0
      for checkbox in checkboxes {
        guard let input = checkbox as? HTML.HTMLInputElement else { continue }
        totalCount += 1
        if input.checked {
          checkedCount += 1
        }
      }
      if totalCount == 0 || checkedCount == 0 {
        selectAll.checked = false
        selectAllEl.indeterminate = false
      } else if checkedCount == totalCount {
        selectAll.checked = true
        selectAllEl.indeterminate = false
      } else {
        selectAll.checked = false
        selectAllEl.indeterminate = true
      }
    }

    private func updateButtonStates() {
      let hasSelection = !selectedUsers().isEmpty
      let disabled = UsersBulkActionState.buttonsDisabled(
        inFlight: inFlight,
        hasSelection: hasSelection,
        hasValidBaseURL: !stringIsEmpty(baseURL)
      )
      for button in actionButtons {
        Self.setDisabled(button, disabled)
      }
    }

    private static func setDisabled(_ button: DOM.Element, _ disabled: Bool) {
      if disabled {
        _ = button.setAttribute("disabled", "disabled")
        _ = button.setAttribute("aria-disabled", "true")
      } else {
        button.removeAttribute("disabled")
        button.removeAttribute("aria-disabled")
      }
    }
  }

  /// Client hydration for ``UsersView`` bulk actions from table selection.
  public class UsersHydration: @unchecked Sendable {
    public static nonisolated(unsafe) var instance: UsersHydration?
    private static nonisolated(unsafe) var activeInstances: [UsersInstance] = []
    private static nonisolated(unsafe) var pageshowBound = false

    public static func hydrateIfPresent() {
      guard document.querySelector(".users-view") != nil else { return }
      if let instance {
        instance.hydrate()
      } else {
        instance = UsersHydration()
      }
    }

    public init() {
      hydrate()
    }

    public func hydrate() {
      Self.pruneDisconnected()
      Self.bindPageshowIfNeeded()
      for root in document.querySelectorAll(".users-view") {
        guard !stringEquals(root.getAttribute(data("users-hydrated")) ?? "", "true"),
          let usersTable = root.querySelector(".users-table")
        else { continue }
        root.setAttribute(data("users-hydrated"), "true")
        Self.activeInstances.append(UsersInstance(root: root, tableEl: usersTable))
      }
    }

    private static func pruneDisconnected() {
      var kept: [UsersInstance] = []
      for inst in activeInstances {
        if inst.root.isConnected {
          kept.append(inst)
        } else {
          inst.invalidateOperations()
        }
      }
      activeInstances = kept
    }

    private static func bindPageshowIfNeeded() {
      guard !pageshowBound else { return }
      pageshowBound = true
      _ = window.addEventListener("pageshow") { _ in
        Self.pruneDisconnected()
        for inst in Self.activeInstances {
          inst.handlePageshow()
        }
      }
    }
  }
#endif
