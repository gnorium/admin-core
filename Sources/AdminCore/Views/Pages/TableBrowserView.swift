#if SERVER
  import CSSBuilder
  import DesignTokens
  import DOMBuilder
  import EmbeddedSwiftUtilities
  import HTMLBuilder
  import WebComponents
  import WebTypes

  /// Routing and behavior options for ``TableBrowserView`` and related row pages.
  public struct TableBrowserConfig: Sendable {
    /// Base URL for this table’s browser routes.
    public let baseURL: String
    /// URL for the “back” control.
    public let backURL: String
    /// Label for the “back” control.
    public let backLabel: String
    /// When `true`, bulk edit/delete and row edit affordances are shown.
    public let editable: Bool
    /// Column name used as the row primary key (default `"id"`).
    public let primaryKey: String

    /// Creates table browser configuration.
    public init(
      baseURL: String = "/admin-console/database",
      backURL: String = "/admin-console/database",
      backLabel: String = "Back to tables",
      editable: Bool = true,
      primaryKey: String = "id"
    ) {
      self.baseURL = baseURL
      self.backURL = backURL
      self.backLabel = backLabel
      self.editable = editable
      self.primaryKey = primaryKey
    }
  }

  /// One row of cell values for ``TableBrowserView``.
  public struct TableRowData: Sendable {
    /// Column name → display value.
    public let cells: [String: String]

    /// Creates a browser row.
    public init(cells: [String: String]) {
      self.cells = cells
    }
  }

  /// Paginated browser for a single database table (columns + rows).
  ///
  /// Pair with `TableBrowserHydration` on the WASM client for selection-driven bulk actions.
  public struct TableBrowserView: HTMLContent {
    let tableName: String
    let columns: [String]
    let rows: [TableRowData]
    let totalCount: Int
    let currentPage: Int
    let totalPages: Int
    let perPage: Int
    let config: TableBrowserConfig

    /// - Parameters:
    ///   - tableName: Table name shown in the header.
    ///   - columns: Column names (order defines column order).
    ///   - rows: Current page of rows.
    ///   - totalCount: Total row count across pages.
    ///   - currentPage: 1-based page index.
    ///   - totalPages: Total number of pages.
    ///   - perPage: Rows per page used to number the `#` column (default `50`).
    ///   - config: URLs and editability.
    public init(
      tableName: String,
      columns: [String],
      rows: [TableRowData],
      totalCount: Int,
      currentPage: Int = 1,
      totalPages: Int = 1,
      perPage: Int = 50,
      config: TableBrowserConfig = TableBrowserConfig()
    ) {
      self.tableName = tableName
      self.columns = columns
      self.rows = rows
      self.totalCount = totalCount
      self.currentPage = max(1, currentPage)
      self.totalPages = max(1, totalPages)
      self.perPage = max(1, perPage)
      self.config = config
    }

    public func build() -> DOM.Node {
      let tableColumns: [TableView.Column] =
        [
          TableView.Column(id: "#", label: "#", width: px(50))
        ]
        + columns.map { column in
          TableView.Column(id: column, label: column, width: px(150))
        }

      let tableRows: [TableView.Row] = rows.enumerated().map { (index, row) in
        let rowID = row.cells[config.primaryKey] ?? "\(index)"
        var cells: [String: String] = ["#": "\((currentPage - 1) * perPage + index + 1)"]
        for column in columns {
          cells[column] = truncateValue(row.cells[column] ?? "")
        }
        return TableView.Row(id: rowID, cells: cells)
      }

      return section {
        // Header
        header {
          h1 { tableName }
            .class("table-browser-title")

          p { "\(formatNumberWithCommas(totalCount)) rows" }
            .class("table-browser-subtitle")
        }
        .class("table-browser-header")

        TableView(
          captionContent: tableName,
          hideCaption: true,
          columns: tableColumns,
          data: tableRows,
          selectionMode: config.editable ? .multiple : nil,
          class: "table-browser-data"
        ) {
          // Action toolbar
          if config.editable {
            div {
              span { "0 selected" }
                .class("selection-count")

              ButtonGroupView(
                buttons: [
                  .init(
                    value: "edit", label: "Edit",
                    icon: IconView(
                      icon: { s in PencilIconView(size: s) }, size: ButtonView.ButtonSize.large.labelIconSize
                    ).build(),
                    disabled: true, size: .large, class: "action-edit"),
                  .init(
                    value: "delete", label: "Delete",
                    icon: IconView(
                      icon: { s in Trash2IconView(size: s) }, size: ButtonView.ButtonSize.large.labelIconSize
                    ).build(),
                    disabled: true, size: .large, class: "action-delete"),
                ],
                class: "action-buttons"
              )
            }
            .class("table-action-toolbar")
            .data("primary-key", config.primaryKey)
          }
        } emptyState: {
          div { "No data" }
            .class("table-browser-empty-title")
          div { "This table has no rows" }
            .class("table-browser-empty-description")
        }

        // Delete is a POST, never a link: a GET that deletes could be set off
        // from another site, which the sign-in cookie (SameSite=Lax) follows.
        // The dialog asks first; its Delete sends the form.
        if config.editable {
          form {
            input()
              .type(.hidden)
              .name("ids")
              .class("table-browser-delete-ids")
            DialogView(
              title: "Delete rows?",
              primaryAction: .init(label: "Delete", color: .red),
              defaultAction: .cancel,
              class: "table-browser-delete-dialog"
            ) {
              p { "They can't be restored." }
                .class("table-browser-delete-note")
            }
          }
          .action("\(config.baseURL)/\(AdminPathEncoding.segment(tableName))/delete")
          .method(.post)
          .class("table-browser-delete-form")
        }

        // Pagination
        if totalPages > 1 {
          let encodedTable = AdminPathEncoding.segment(tableName)
          PaginationView(
            currentPage: currentPage,
            totalPages: totalPages,
            previousUrl: currentPage > 1
              ? "\(config.baseURL)/\(encodedTable)?page=\(currentPage - 1)" : nil,
            nextUrl: currentPage < totalPages
              ? "\(config.baseURL)/\(encodedTable)?page=\(currentPage + 1)" : nil,
            class: "table-browser-pagination"
          )
        }
      }
      .class("table-browser-view")
      .data("table", tableName)
      .data("base-url", config.baseURL)
      .style {
        selector("&") {
          display(.flex)
          flexDirection(.column)
          gap(spacing24)
        }
        descendant(".table-browser-header") {
          display(.flex)
          flexDirection(.column)
          gap(spacing8)
          paddingBlockEnd(spacing24)
          borderBlockEnd(borderWidthBase, .solid, borderColorBase)
        }
        descendant(".table-browser-title") {
          fontFamily(typographyFontMono)
          fontSize(fontSizeXXLarge24)
          color(colorBase)
          margin(0)
        }
        descendant(".table-browser-subtitle") {
          fontFamily(typographyFontSans)
          fontSize(fontSizeMedium16)
          color(colorSubtle)
          margin(0)
        }
        descendant(".selection-count") {
          fontSize(fontSizeMedium16)
          color(colorSubtle)
          fontFamily(typographyFontSans)
          whiteSpace(.nowrap)
        }
        descendant(".table-action-toolbar") {
          display(.flex)
          justifyContent(.spaceBetween)
          alignItems(.center)
          width(perc(100))
        }
        descendant(".table-browser-empty-title") {
          fontSize(fontSizeLarge18)
          fontWeight(fontWeightSemiBold)
          marginBlockEnd(spacing8)
        }
        descendant(".table-browser-empty-description") { color(colorSubtle) }
        descendant(".table-browser-data .table-row") { cursor(.pointer) }
        // No box of its own: the dialog is an overlay, so the form takes no
        // place (and no gap) in the page's column.
        descendant(".table-browser-delete-form") { display(.contents) }
        descendant(".table-browser-delete-note") {
          margin(0)
          fontFamily(typographyFontSans)
          fontSize(fontSizeMedium16)
          lineHeight(lineHeightSmall22)
          color(colorBase)
        }
      }
    }

    private func truncateValue(_ value: String) -> String {
      if value.count > 50 {
        return String(value.prefix(47)) + "..."
      }
      return value
    }
  }
#endif

#if CLIENT
  import DOMBuilder
  import EmbeddedSwiftUtilities
  import HTMLBuilder
  import WebAPIs
  import WebComponents
  import WebTypes

  /// Client hydration for ``TableBrowserView`` (bulk actions, row navigation, selection count).
  enum AdminDeletePayload {
    static func encode(_ ids: [String]) -> String {
      let quoted = ids.map { stringJoin(["\"", jsonEscapeString($0), "\""], separator: "") }
      return stringJoin(["[", stringJoin(quoted, separator: ","), "]"], separator: "")
    }
  }

  public class TableBrowserHydration: @unchecked Sendable {
    public static nonisolated(unsafe) var instance: TableBrowserHydration?

    public static func hydrateIfPresent() {
      guard document.querySelector(".table-browser-view") != nil else { return }
      instance = TableBrowserHydration()
    }

    private var rootEl: DOM.Element?
    private var selectionCountEl: DOM.Element?
    private var editButton: DOM.Element?
    private var deleteButton: DOM.Element?
    private var selectedRowIDs: [String] = []
    private var tableName: String = ""
    private var baseURL: String = ""
    private var deleting: Bool = false

    public init() {
      hydrate()
    }

    private func hydrate() {
      guard let root = document.querySelector(".table-browser-view"),
        !stringEquals(root.getAttribute(data("table-browser-hydrated")) ?? "", "true"),
        let tableView = root.querySelector(".table-browser-data")
      else { return }
      root.setAttribute(data("table-browser-hydrated"), "true")
      rootEl = root

      // Read routing config unconditionally from .table-browser-view so read-only
      // tables (editable: false) never fall back to empty baseURL/tableName.
      tableName = root.getAttribute(data("table")) ?? ""
      baseURL = root.getAttribute(data("base-url")) ?? ""
      if stringIsEmpty(tableName) || stringIsEmpty(baseURL),
        let toolbar = root.querySelector(".table-action-toolbar")
      {
        if stringIsEmpty(tableName) { tableName = toolbar.getAttribute(data("table")) ?? "" }
        if stringIsEmpty(baseURL) { baseURL = toolbar.getAttribute(data("base-url")) ?? "" }
      }

      selectionCountEl = root.querySelector(".selection-count")
      editButton = root.querySelector(".action-edit")
      deleteButton = root.querySelector(".action-delete")

      _ = window.addEventListener("pageshow") { [self] _ in
        self.deleting = false
      }

      // Listen for selection changes from TableView; read checkbox values directly
      // so primary keys containing commas are preserved intact.
      _ = tableView.addEventListener("table-selection-change") { [self] (_: Event) in
        let checkboxes = tableView.querySelectorAll("input[name='row-selection']")
        self.selectedRowIDs = checkboxes.compactMap { el in
          guard let input = el as? HTML.HTMLInputElement, input.checked, !stringIsEmpty(input.value) else {
            return nil
          }
          return input.value
        }
        self.updateButtonStates()
      }

      // Edit button
      if let editBtn = editButton {
        _ = editBtn.addEventListener(.click) { [self] (event: Event) in
          guard self.selectedRowIDs.count == 1, let rowID = self.selectedRowIDs.first,
            !stringIsEmpty(self.baseURL), !stringIsEmpty(self.tableName)
          else {
            return
          }
          window.location.href =
            "\(self.baseURL)/\(encodeURIComponent(self.tableName))/\(encodeURIComponent(rowID))/edit"
        }
      }

      // Delete: the dialog asks, naming how many; its Delete posts the form.
      if let deleteBtn = deleteButton,
        let form = root.querySelector(".table-browser-delete-form"),
        let ids = form.querySelector(".table-browser-delete-ids"),
        let dialog = form.querySelector(".table-browser-delete-dialog")
      {
        let close: @Sendable () -> Void = { DialogView.close(dialog) }
        _ = deleteBtn.addEventListener(.click) { [self] (event: Event) in
          guard !self.selectedRowIDs.isEmpty else { return }
          let count = self.selectedRowIDs.count
          (ids as? HTML.HTMLInputElement)?.value = AdminDeletePayload.encode(self.selectedRowIDs)
          dialog.querySelector(".dialog-header-title")?.textContent =
            count == 1 ? "Delete 1 row?" : "Delete \(count) rows?"
          DialogView.showModal(dialog, opener: deleteBtn)
        }
        _ = dialog.addEventListener("dialog-primary") { [self] _ in
          guard !self.deleting else { return }
          self.deleting = true
          close()
          (form as? HTML.HTMLFormElement)?.submit()
        }
        _ = dialog.addEventListener("dialog-default") { _ in
          close()
        }
      }

      // Clickable rows—navigate to row detail view
      let rows = tableView.querySelectorAll(".table-row")
      for row in rows {
        _ = row.addEventListener(.click) { [self] (event: Event) in
          if event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey
            || event.button != 0
          {
            return
          }
          if let target = event.target,
            target.closest(
              "a, button, input, label, select, textarea, summary, [role='button'], [role='link'], [data-tooltip-trigger], .table-selection-container"
            ) != nil
          {
            return
          }
          if let rowID = row.getAttribute("data-row-id"),
            !stringIsEmpty(self.baseURL), !stringIsEmpty(self.tableName), !stringIsEmpty(rowID)
          {
            window.location.href =
              "\(self.baseURL)/\(encodeURIComponent(self.tableName))/\(encodeURIComponent(rowID))"
          }
        }
      }
    }

    private func updateButtonStates() {
      let count = selectedRowIDs.count

      // Re-query within this table browser instance to keep multi-instance isolation.
      let countEl = rootEl?.querySelector(".selection-count") ?? selectionCountEl
      let editBtn = rootEl?.querySelector(".action-edit") ?? editButton
      let deleteBtn = rootEl?.querySelector(".action-delete") ?? deleteButton

      if let el = countEl {
        el.textContent = "\(count) selected"
      }

      // A disabled ButtonView carries both `disabled` and `aria-disabled`,
      // so both change: this set only the `disabled` property before, the
      // `aria-disabled` mark stayed, and the buttons stayed disabled
      // whatever was selected.
      if let btn = editBtn {
        Self.setDisabled(btn, count != 1)
      }

      if let btn = deleteBtn {
        Self.setDisabled(btn, count == 0)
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
#endif
