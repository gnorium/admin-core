import EmbeddedSwiftUtilities

/// Pure WASM-safe delete dialog title builder shared by `TableBrowserHydration`
/// and host unit tests.
internal enum TableBrowserDeletePrompt {
  static func title(selectedCount: Int, singleRowLabel: String?) -> String {
    if selectedCount == 1 {
      if let singleRowLabel {
        let trimmed = stringTrim(singleRowLabel)
        if !stringIsEmpty(trimmed) {
          return stringJoin(["Delete row ", trimmed, "?"], separator: "")
        }
      }
      return "Delete 1 row?"
    }
    return stringJoin(["Delete ", intToString(selectedCount), " rows?"], separator: "")
  }
}

#if SERVER
  import CSSBuilder
  import DesignTokens
  import DOMBuilder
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
    /// When `true`, the primary key column is masked/confidential and row
    /// links, selection, edit, and delete actions are suppressed.
    public let primaryKeyMasked: Bool

    /// Creates table browser configuration.
    public init(
      baseURL: String? = nil,
      backURL: String? = nil,
      backLabel: String = "Back to tables",
      editable: Bool = true,
      primaryKey: String = "id",
      primaryKeyMasked: Bool = false
    ) {
      let defaultBase = Configuration.shared.route("database")
      self.baseURL = AdminPathEncoding.normalizedBaseURL(baseURL ?? defaultBase)
      self.backURL = AdminPathEncoding.normalizedBaseURL(backURL ?? defaultBase)
      self.backLabel = backLabel
      self.editable = editable
      self.primaryKey = primaryKey
      self.primaryKeyMasked = primaryKeyMasked
    }
  }

  /// Schema-derived metadata for one database table column.
  ///
  /// ``TableRowCreatorView`` excludes columns strictly by `isGenerated || isReadOnly`,
  /// never by hardcoded column names such as `"id"`.
  public struct TableColumnMetadata: Sendable, Equatable {
    /// SQL column name.
    public let name: String
    /// Whether the column is part of the primary key.
    public let isPrimaryKey: Bool
    /// Whether values are generated (`SERIAL`, `IDENTITY`, `GENERATED ALWAYS`, or sequence default).
    public let isGenerated: Bool
    /// Whether the column is system-managed and non-editable (e.g. `content_hash`, `created_at`, `updated_at`).
    public let isReadOnly: Bool
    /// Whether the column permits SQL `NULL`.
    public let isNullable: Bool
    /// Whether the column defines a server default expression.
    public let hasDefault: Bool

    public init(
      name: String,
      isPrimaryKey: Bool = false,
      isGenerated: Bool = false,
      isReadOnly: Bool = false,
      isNullable: Bool = false,
      hasDefault: Bool = false
    ) {
      self.name = name
      self.isPrimaryKey = isPrimaryKey
      self.isGenerated = isGenerated
      self.isReadOnly = isReadOnly
      self.isNullable = isNullable
      self.hasDefault = hasDefault
    }
  }

  /// Overflow-safe ordinal numbering and synthetic column key allocation.
  internal enum AdminTableOrdinal {
    /// Computes 1-based `(currentPage - 1) * perPage + rowIndex + 1` without integer overflow.
    static func rowNumberString(currentPage: Int, perPage: Int, rowIndex: Int) -> String {
      let p = UInt64(max(1, currentPage) - 1)
      let pp = UInt64(max(1, perPage))
      let offset = UInt64(max(0, rowIndex))
      let mul = p.multipliedReportingOverflow(by: pp)
      if !mul.overflow {
        let add1 = mul.partialValue.addingReportingOverflow(offset)
        if !add1.overflow {
          let add2 = add1.partialValue.addingReportingOverflow(1)
          if !add2.overflow {
            return String(add2.partialValue)
          }
        }
      }
      // Exact base-10 fallback for extreme combinations (e.g. Int.max × Int.max).
      var digits: [UInt8] = [1]
      let pDigits = Array(String(p).utf8).map { $0 - 48 }
      let ppDigits = Array(String(pp).utf8).map { $0 - 48 }
      if p > 0 && pp > 0 {
        var product = [UInt8](repeating: 0, count: pDigits.count + ppDigits.count)
        for i in stride(from: pDigits.count - 1, through: 0, by: -1) {
          var carry: UInt16 = 0
          for j in stride(from: ppDigits.count - 1, through: 0, by: -1) {
            let idx = i + j + 1
            let sum = UInt16(product[idx]) + UInt16(pDigits[i]) * UInt16(ppDigits[j]) + carry
            product[idx] = UInt8(sum % 10)
            carry = sum / 10
          }
          product[i] = UInt8(UInt16(product[i]) + carry)
        }
        var firstNonZero = 0
        while firstNonZero < product.count - 1 && product[firstNonZero] == 0 {
          firstNonZero += 1
        }
        digits = Array(product[firstNonZero...])
        // Add 1 + offset
        let addValue = UInt128AddOne(offset)
        digits = addDecimal(digits, addValue)
      } else {
        digits = addDecimal(digits, Array(String(offset).utf8).map { $0 - 48 })
      }
      return String(decoding: digits.map { $0 + 48 }, as: UTF8.self)
    }

    private static func UInt128AddOne(_ value: UInt64) -> [UInt8] {
      let base = Array(String(value).utf8).map { $0 - 48 }
      return addDecimal(base, [1])
    }

    private static func addDecimal(_ lhs: [UInt8], _ rhs: [UInt8]) -> [UInt8] {
      var out: [UInt8] = []
      out.reserveCapacity(max(lhs.count, rhs.count) + 1)
      var i = lhs.count - 1
      var j = rhs.count - 1
      var carry: UInt8 = 0
      while i >= 0 || j >= 0 || carry > 0 {
        let a: UInt8 = i >= 0 ? lhs[i] : 0
        let b: UInt8 = j >= 0 ? rhs[j] : 0
        let sum = a + b + carry
        out.append(sum % 10)
        carry = sum / 10
        i -= 1
        j -= 1
      }
      return out.reversed()
    }

    /// Returns a synthetic column ID guaranteed not to collide with any real column name.
    static func syntheticOrdinalColumnID(avoiding columns: [String]) -> String {
      let existing = Set(columns)
      let base = "__gnorium_ordinal__"
      if !existing.contains(base) { return base }
      var suffix = 1
      while existing.contains("\(base)\(suffix)") {
        suffix += 1
      }
      return "\(base)\(suffix)"
    }
  }

  /// One row of cell values for ``TableBrowserView``.
  public struct TableRowData: Sendable {
    /// Column name → display value.
    public let cells: [String: String]
    /// Opaque row concurrency version token emitted as `data-row-version`.
    public let rowVersion: String?
    /// Columns holding SQL `NULL` (rendered distinctly from literal `"NULL"`).
    public let nullColumns: Set<String>
    /// Columns whose values were truncated for browser display.
    public let truncatedColumns: Set<String>
    /// Whether this row permits navigation, selection, editing, and deletion.
    public let actionable: Bool

    /// Creates a browser row.
    public init(
      cells: [String: String],
      rowVersion: String? = nil,
      nullColumns: Set<String> = [],
      truncatedColumns: Set<String> = [],
      actionable: Bool = true
    ) {
      self.cells = cells
      self.rowVersion = rowVersion
      self.nullColumns = nullColumns
      self.truncatedColumns = truncatedColumns
      self.actionable = actionable
    }
  }

  /// Shared identity validation and DOM sanitizing for admin data tables.
  internal enum AdminTableIdentity {
    /// Returns `raw` when it is a non-empty, non-whitespace identifier; otherwise `nil`.
    /// Never substitutes a row index.
    static func validRowID(_ raw: String?) -> String? {
      guard let raw, !raw.isEmpty, !raw.allSatisfy(\.isWhitespace) else {
        return nil
      }
      return raw
    }

    /// Removes selection inputs and `data-row-id` from rows marked
    /// `data-row-actionable="false"` while keeping the selection cell so
    /// remaining columns stay aligned with `<thead>`.
    static func stripUnactionableRowControls(in node: DOM.Node) {
      if let fragment = node as? DOM.DocumentFragment {
        for child in fragment.children {
          stripUnactionableRowControls(in: child)
        }
        return
      }
      guard let element = node as? DOM.Element else { return }
      if element.tag == "tr", attribute("data-row-actionable", in: element) == "false" {
        element.attributes.removeAll { $0.0 == "data-row-id" }
        for child in element.children {
          clearSelectionContainer(in: child)
        }
        return
      }
      for child in element.children {
        stripUnactionableRowControls(in: child)
      }
    }

    private static func clearSelectionContainer(in node: DOM.Node) {
      if let fragment = node as? DOM.DocumentFragment {
        for child in fragment.children {
          clearSelectionContainer(in: child)
        }
        return
      }
      guard let element = node as? DOM.Element else { return }
      if hasClass("table-selection-container", in: element) {
        element.children = []
        return
      }
      for child in element.children {
        clearSelectionContainer(in: child)
      }
    }

    private static func attribute(_ name: String, in element: DOM.Element) -> String? {
      element.attributes.first(where: { $0.0 == name })?.1
    }

    private static func hasClass(_ className: String, in element: DOM.Element) -> Bool {
      guard let classes = attribute("class", in: element) else { return false }
      return classes.split(whereSeparator: \.isWhitespace).contains(Substring(className))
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
    ///   - perPage: Rows per page used to number the `#` column (default `PaginationView.perPage`).
    ///   - config: URLs and editability.
    public init(
      tableName: String,
      columns: [String],
      rows: [TableRowData],
      totalCount: Int,
      currentPage: Int = 1,
      totalPages: Int = 1,
      perPage: Int = PaginationView.perPage,
      config: TableBrowserConfig = TableBrowserConfig()
    ) {
      self.tableName = tableName
      self.columns = columns
      self.rows = rows
      self.totalCount = max(0, totalCount)
      let normalizedTotalPages = max(1, totalPages)
      self.totalPages = normalizedTotalPages
      self.currentPage = min(max(1, currentPage), normalizedTotalPages)
      self.perPage = max(1, perPage)
      self.config = config
    }

    public func build() -> DOM.Node {
      let ordinalColumnID = AdminTableOrdinal.syntheticOrdinalColumnID(avoiding: columns)
      let tableColumns: [TableView.Column] =
        [
          TableView.Column(id: ordinalColumnID, label: "#", sortable: false, align: .number, width: px(50))
        ]
        + columns.map { column in
          TableView.Column(id: column, label: column, sortable: false, width: px(150))
        }

      let encodedTable = AdminPathEncoding.segment(tableName)
      let canBuildDetailURL = !config.baseURL.isEmpty && !tableName.isEmpty
      let resolvedRowIDs: [String?] = rows.map { row in
        guard !config.primaryKeyMasked,
          !config.primaryKey.isEmpty,
          row.actionable,
          !row.nullColumns.contains(config.primaryKey)
        else { return nil }
        return AdminTableIdentity.validRowID(row.cells[config.primaryKey])
      }
      let hasActionableRows = resolvedRowIDs.contains { $0 != nil }
      let canEditRows = config.editable && !config.primaryKeyMasked && canBuildDetailURL && hasActionableRows

      let tableRows: [TableView.Row] = zip(rows.enumerated(), resolvedRowIDs).map { entry, rowID in
        let (index, row) = entry
        let displayRowNumber = AdminTableOrdinal.rowNumberString(
          currentPage: currentPage,
          perPage: perPage,
          rowIndex: index
        )
        var cells: [String: DOM.Node] = [ordinalColumnID: DOM.Text(displayRowNumber)]
        for column in columns {
          let rawValue = row.cells[column] ?? ""
          if row.nullColumns.contains(column) {
            cells[column] = span { "NULL" }
              .class("table-browser-badge-null")
              .data("cell-state", "null")
              .addingAttribute("title", "SQL NULL")
              .build()
          } else if rawValue == "[redacted]" {
            cells[column] = span { rawValue }
              .class("table-browser-badge-redacted")
              .data("cell-state", "redacted")
              .addingAttribute("title", "Redacted value")
              .build()
          } else if row.truncatedColumns.contains(column) {
            cells[column] = span {
              span { rawValue }
                .class("table-browser-cell-text")
              span { "truncated" }
                .class("table-browser-badge-truncated")
                .data("cell-state", "truncated")
            }
            .class("table-browser-cell-wrapped")
            .addingAttribute("title", "Truncated preview")
            .build()
          } else if rawValue == "NULL" {
            cells[column] = span { rawValue }
              .class("table-browser-cell-literal")
              .data("cell-state", "literal")
              .addingAttribute("title", "Literal text \"NULL\"")
              .build()
          } else {
            cells[column] = DOM.Text(rawValue)
          }
        }
        let detailURL: String? =
          if let rowID, canBuildDetailURL {
            AdminPathEncoding.join(config.baseURL, [encodedTable, AdminPathEncoding.segment(rowID)])
          } else {
            nil
          }
        var rowDataAttributes: [TableView.AttributePair] = [
          TableView.AttributePair("row-label", rowID ?? "")
        ]
        if rowID != nil {
          if let rowVersion = row.rowVersion, !rowVersion.isEmpty {
            rowDataAttributes.append(TableView.AttributePair("row-version", rowVersion))
          }
        } else {
          rowDataAttributes.append(TableView.AttributePair("row-actionable", "false"))
        }
        return TableView.Row(
          id: rowID ?? "",
          cells: cells,
          url: detailURL,
          dataAttributes: rowDataAttributes,
          selectionLabel: "Select row \(rowID ?? displayRowNumber)"
        )
      }

      let tableNode = TableView(
        captionContent: tableName,
        hideCaption: true,
        columns: tableColumns,
        data: tableRows,
        selectionMode: canEditRows ? .multiple : nil,
        class: "table-browser-data"
      ) {
        // Action toolbar
        if canEditRows {
          div {
            span { "0 selected" }
              .class("selection-count")
              .role(.status)
              .addingAttribute("aria-atomic", "true")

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
        div { "This table has no rows." }
          .class("table-browser-empty-description")
      }
      .build()
      AdminTableIdentity.stripUnactionableRowControls(in: tableNode)

      return section {
        // Header
        header {
          h1 { tableName }
            .class("table-browser-title")

          p { "\(formatNumberWithCommas(totalCount)) rows" }
            .class("table-browser-subtitle")
        }
        .class("table-browser-header")

        tableNode

        // Delete is a POST, never a link: a GET that deletes could be set off
        // from another site, which the sign-in cookie (SameSite=Lax) follows.
        // The dialog asks first; its Delete sends the form.
        if canEditRows {
          form {
            input()
              .type(.hidden)
              .name("targets")
              .class("table-browser-delete-targets")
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
          .action(AdminPathEncoding.join(config.baseURL, [encodedTable, "delete"]))
          .method(.post)
          .class("table-browser-delete-form")
        }

        // Pagination
        if totalPages > 1 && canBuildDetailURL {
          let tableBaseURL = AdminPathEncoding.join(config.baseURL, [encodedTable])
          PaginationView(
            currentPage: currentPage,
            totalPages: totalPages,
            previousUrl: currentPage > 1
              ? "\(tableBaseURL)?page=\(currentPage - 1)" : nil,
            nextUrl: currentPage < totalPages
              ? "\(tableBaseURL)?page=\(currentPage + 1)" : nil,
            class: "table-browser-pagination"
          )
        }
      }
      .class("table-browser-view")
      .data("table", tableName)
      .data("base-url", config.baseURL)
      .data("primary-key", config.primaryKey)
      .data("primary-key-masked", config.primaryKeyMasked ? "true" : "false")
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
          minWidth(0)
          paddingBlockEnd(spacing24)
          borderBlockEnd(borderWidthBase, .solid, borderColorSubtle)
        }
        descendant(".table-browser-title") {
          fontFamily(typographyFontMono)
          fontSize(fontSizeXXLarge24)
          color(colorBase)
          margin(0)
          overflowWrap(.anywhere)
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
        }
        descendant(".table-browser-empty-description") { color(colorSubtle) }
        descendant(".table-browser-data .table-row-link") { cursor(.pointer) }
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
        descendant(".table-browser-cell-wrapped") {
          display(.inlineFlex)
          alignItems(.center)
          gap(spacing4)
          minWidth(0)
        }
        descendant(".table-browser-badge-null") {
          fontFamily(typographyFontMono)
          fontSize(fontSizeXSmall12)
          fontWeight(fontWeightSemiBold)
          color(colorSubtle)
        }
        descendant(".table-browser-badge-redacted") {
          fontFamily(typographyFontMono)
          fontSize(fontSizeXSmall12)
          fontWeight(fontWeightSemiBold)
          color(colorSubtle)
        }
        descendant(".table-browser-badge-truncated") {
          fontFamily(typographyFontSans)
          fontSize(fontSizeXSmall12)
          fontWeight(fontWeightSemiBold)
          color(colorSubtle)
          whiteSpace(.nowrap)
        }
        descendant(".table-browser-cell-literal") {
          fontFamily(typographyFontMono)
          color(colorBase)
        }
      }
    }
  }
#endif

#if CLIENT
  import DOMBuilder
  import HTMLBuilder
  import WebAPIs
  import WebComponents
  import WebTypes

  /// Client hydration for ``TableBrowserView`` (bulk actions, row navigation, selection count).
  enum AdminDeletePayload {
    static func isValidID(_ id: String) -> Bool {
      !stringIsEmpty(stringTrim(id))
    }

    static func sanitize(_ ids: [String]) -> [String] {
      ids.filter { isValidID($0) }
    }

    static func encodeTargets(_ targets: [(id: String, rowVersion: String)]) -> String {
      let valid = targets.filter { isValidID($0.id) }
      let encoded = valid.map { target in
        stringJoin(
          [
            "{\"id\":\"",
            jsonEscapeString(target.id),
            "\",\"rowVersion\":\"",
            jsonEscapeString(target.rowVersion),
            "\"}",
          ],
          separator: ""
        )
      }
      return stringJoin(["{\"targets\":[", stringJoin(encoded, separator: ","), "]}"], separator: "")
    }
  }

  private final class TableBrowserInstance: @unchecked Sendable {
    private struct SelectedRow {
      let id: String
      let label: String
      let rowVersion: String
    }

    let root: DOM.Element
    private let tableView: DOM.Element
    private var selectionCountEl: DOM.Element?
    private var editButton: DOM.Element?
    private var deleteButton: DOM.Element?
    private var selectedRows: [SelectedRow] = []
    private var tableName: String = ""
    private var baseURL: String = ""
    private var primaryKeyMasked: Bool = false
    private var deleting: Bool = false

    init(root: DOM.Element, tableView: DOM.Element) {
      self.root = root
      self.tableView = tableView

      // Read routing config unconditionally from .table-browser-view so read-only
      // tables (editable: false) never fall back to empty baseURL/tableName.
      tableName = root.getAttribute(data("table")) ?? ""
      baseURL = AdminPathEncoding.normalizedBaseURL(root.getAttribute(data("base-url")) ?? "")
      primaryKeyMasked = stringEquals(root.getAttribute(data("primary-key-masked")) ?? "", "true")
      if stringIsEmpty(tableName) || stringIsEmpty(baseURL),
        let toolbar = root.querySelector(".table-action-toolbar")
      {
        if stringIsEmpty(tableName) { tableName = toolbar.getAttribute(data("table")) ?? "" }
        if stringIsEmpty(baseURL) {
          baseURL = AdminPathEncoding.normalizedBaseURL(toolbar.getAttribute(data("base-url")) ?? "")
        }
      }

      selectionCountEl = root.querySelector(".selection-count")
      editButton = root.querySelector(".action-edit")
      deleteButton = root.querySelector(".action-delete")

      // Listen for selection changes from TableView; read checkbox values directly
      // so primary keys containing commas are preserved intact, and ignore missing/empty IDs.
      _ = tableView.addEventListener("table-selection-change") { [self] (_: Event) in
        self.selectedRows = self.collectSelectedRows()
        self.updateButtonStates()
      }

      // Edit button
      if let editBtn = editButton {
        _ = editBtn.addEventListener(.click) { [self] (_: Event) in
          guard !self.deleting, !self.primaryKeyMasked else { return }
          let validRows = self.selectedRows.filter { AdminDeletePayload.isValidID($0.id) }
          guard validRows.count == 1, let rowID = validRows.first?.id,
            !stringIsEmpty(self.baseURL), !stringIsEmpty(self.tableName)
          else {
            return
          }
          window.location.href = AdminPathEncoding.join(
            self.baseURL,
            [AdminPathEncoding.segment(self.tableName), AdminPathEncoding.segment(rowID), "edit"]
          )
        }
      }

      // Delete: the dialog asks, naming the row (or count); its Delete posts `{ targets: [{ id, rowVersion }] }`.
      if let deleteBtn = deleteButton,
        let form = root.querySelector(".table-browser-delete-form"),
        let targetsInput = form.querySelector(".table-browser-delete-targets"),
        let dialog = form.querySelector(".table-browser-delete-dialog")
      {
        let close: @Sendable () -> Void = { DialogView.close(dialog) }
        _ = deleteBtn.addEventListener(.click) { [self] (_: Event) in
          guard !self.deleting, !self.primaryKeyMasked else { return }
          let validRows = self.selectedRows.filter { AdminDeletePayload.isValidID($0.id) }
          guard !validRows.isEmpty else { return }
          let count = validRows.count
          (targetsInput as? HTML.HTMLInputElement)?.value = AdminDeletePayload.encodeTargets(
            validRows.map { (id: $0.id, rowVersion: $0.rowVersion) }
          )
          let title = TableBrowserDeletePrompt.title(
            selectedCount: count,
            singleRowLabel: validRows.first?.label
          )
          if let titleEl = dialog.querySelector(".dialog-header-title") {
            titleEl.textContent = title
          }
          _ = dialog.setAttribute("aria-label", title)
          DialogView.showModal(dialog, opener: deleteBtn)
        }
        _ = dialog.addEventListener("dialog-primary") { [self] _ in
          guard !self.deleting, !self.primaryKeyMasked else { return }
          let validRows = self.selectedRows.filter { AdminDeletePayload.isValidID($0.id) }
          guard !validRows.isEmpty else {
            close()
            return
          }
          (targetsInput as? HTML.HTMLInputElement)?.value = AdminDeletePayload.encodeTargets(
            validRows.map { (id: $0.id, rowVersion: $0.rowVersion) }
          )
          self.deleting = true
          self.updateButtonStates()
          close()
          (form as? HTML.HTMLFormElement)?.submit()
        }
        _ = dialog.addEventListener("dialog-default") { _ in
          close()
        }
      }

      // Whole-row pointer convenience when TableHydration hasn't already bound `tr[data-url]`.
      // Actionable rows carry an encoded `data-url` and a native first-cell link; masked/keyless rows do not.
      if !self.primaryKeyMasked {
        let rows = tableView.querySelectorAll("tr.table-row[data-url]:not([data-url=''])")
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
      }

      selectedRows = collectSelectedRows()
      updateButtonStates()
    }

    func handlePageshow() {
      deleting = false
      selectedRows = collectSelectedRows()
      updateButtonStates()
    }

    private func collectSelectedRows() -> [SelectedRow] {
      guard !primaryKeyMasked else { return [] }
      let checkboxes = tableView.querySelectorAll("input[name='row-selection']")
      return checkboxes.compactMap { el in
        guard let input = el as? HTML.HTMLInputElement, input.checked else {
          return nil
        }
        let row = input.closest("tr")
        if let row,
          stringEquals(row.getAttribute(data("row-actionable")) ?? "", "false")
        {
          return nil
        }
        let id = input.value
        guard AdminDeletePayload.isValidID(id) else {
          return nil
        }
        let attrLabel = stringTrim(row?.getAttribute(data("row-label")) ?? "")
        let label = stringIsEmpty(attrLabel) ? id : attrLabel
        let rowVersion = row?.getAttribute(data("row-version")) ?? ""
        return SelectedRow(id: id, label: label, rowVersion: rowVersion)
      }
    }

    private func updateButtonStates() {
      let count = AdminDeletePayload.sanitize(selectedRows.map { $0.id }).count

      // Re-query within this table browser instance to keep multi-instance isolation.
      let countEl = root.querySelector(".selection-count") ?? selectionCountEl
      let editBtn = root.querySelector(".action-edit") ?? editButton
      let deleteBtn = root.querySelector(".action-delete") ?? deleteButton

      if let el = countEl {
        el.textContent = stringJoin([intToString(count), " selected"], separator: "")
      }

      // A disabled ButtonView carries both `disabled` and `aria-disabled`,
      // so both change: this set only the `disabled` property before, the
      // `aria-disabled` mark stayed, and the buttons stayed disabled
      // whatever was selected.
      if let btn = editBtn {
        Self.setDisabled(btn, deleting || primaryKeyMasked || count != 1)
      }

      if let btn = deleteBtn {
        Self.setDisabled(btn, deleting || primaryKeyMasked || count == 0)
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

  public class TableBrowserHydration: @unchecked Sendable {
    public static nonisolated(unsafe) var instance: TableBrowserHydration?
    private static nonisolated(unsafe) var activeInstances: [TableBrowserInstance] = []
    private static nonisolated(unsafe) var pageshowBound = false

    public static func hydrateIfPresent() {
      guard document.querySelector(".table-browser-view") != nil else { return }
      if let instance {
        instance.hydrateAll()
      } else {
        instance = TableBrowserHydration()
      }
    }

    public init() {
      hydrateAll()
    }

    private func hydrateAll() {
      Self.pruneDisconnected()
      Self.bindPageshowIfNeeded()
      for root in document.querySelectorAll(".table-browser-view") {
        guard !stringEquals(root.getAttribute(data("table-browser-hydrated")) ?? "", "true"),
          let tableView = root.querySelector(".table-browser-data")
        else { continue }
        root.setAttribute(data("table-browser-hydrated"), "true")
        Self.activeInstances.append(TableBrowserInstance(root: root, tableView: tableView))
      }
    }

    private static func pruneDisconnected() {
      activeInstances = activeInstances.filter { $0.root.isConnected }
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
