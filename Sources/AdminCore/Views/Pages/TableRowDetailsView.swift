import EmbeddedSwiftUtilities

/// Strict response validation for async Admin Console `fetch()` mutations so an
/// auth/MFA redirect followed to an HTML sign-in page (HTTP 200) is never
/// treated as a successful write.
internal enum AdminFetchResponseCheck {
  static func isModerationSuccess(status: Int, body: String) -> Bool {
    if status == 204 { return true }
    guard status == 200 else { return false }
    guard case .success(let members) = parseJSONObjectMembers(body) else { return false }

    var hasUserID = false
    var hasStatus = false
    var hasSucceeded = false

    for (key, rawValue) in members {
      if stringEquals(key, "userID") {
        if hasUserID { return false }
        guard let decoded = jsonStringLiteral(rawValue), !stringIsEmpty(decoded) else {
          return false
        }
        hasUserID = true
      } else if stringEquals(key, "status") {
        if hasStatus { return false }
        guard let decoded = jsonStringLiteral(rawValue), !stringIsEmpty(decoded) else {
          return false
        }
        hasStatus = true
      } else if stringEquals(key, "succeeded") {
        if hasSucceeded { return false }
        guard stringEquals(rawValue, "true") else { return false }
        hasSucceeded = true
      }
    }

    return hasUserID && hasStatus && hasSucceeded
  }

  static func isJSONContentType(_ contentType: String?) -> Bool {
    guard let contentType else { return false }
    let trimmed = stringLowercased(stringTrim(contentType))
    if stringEquals(trimmed, "application/json") { return true }
    return stringStartsWith(trimmed, "application/json;")
      || stringStartsWith(trimmed, "application/json ")
      || stringStartsWith(trimmed, "application/json\t")
  }

  static func isDeleteRowsSuccess(
    status: Int,
    body: String,
    requestedIDs: [String]? = nil,
    contentType: String? = "application/json",
    redirected: Bool = false
  ) -> Bool {
    guard !redirected, status == 200, isJSONContentType(contentType) else { return false }
    guard case .success(let members) = parseJSONObjectMembers(body) else { return false }

    var deletedCount: Int?
    var deletedIDs: [String]?

    for (key, rawValue) in members {
      if stringEquals(key, "deletedCount") {
        if deletedCount != nil { return false }
        guard let parsedCount = parseNonNegativeJSONInt(rawValue) else { return false }
        deletedCount = parsedCount
      } else if stringEquals(key, "deletedIDs") {
        if case .some = deletedIDs { return false }
        guard case .success(let items) = parseJSONArrayElements(rawValue) else { return false }
        var decoded: [String] = []
        decoded.reserveCapacity(items.count)
        for item in items {
          guard let value = jsonStringLiteral(item), !stringIsEmpty(value) else { return false }
          decoded.append(value)
        }
        deletedIDs = decoded
      }
    }

    guard let count = deletedCount, let returnedIDs = deletedIDs else { return false }
    guard count == returnedIDs.count else { return false }

    // Reject duplicate returned IDs.
    var seenReturned: [String] = []
    seenReturned.reserveCapacity(returnedIDs.count)
    for id in returnedIDs {
      let key = normalizeIDForMatch(id)
      if seenReturned.contains(where: { stringEquals($0, key) }) { return false }
      seenReturned.append(key)
    }

    if let requestedIDs {
      var expectedKeys: [String] = []
      expectedKeys.reserveCapacity(requestedIDs.count)
      for id in requestedIDs where !stringIsEmpty(id) {
        let key = normalizeIDForMatch(id)
        if !expectedKeys.contains(where: { stringEquals($0, key) }) {
          expectedKeys.append(key)
        }
      }
      guard !expectedKeys.isEmpty, expectedKeys.count == seenReturned.count else { return false }
      for expected in expectedKeys {
        if !seenReturned.contains(where: { stringEquals($0, expected) }) { return false }
      }
    }

    return true
  }

  /// Normalizes canonical 36-byte UUID strings to lowercase for matching PostgreSQL `upper(pk::text)`
  /// output against requested UUIDs while keeping all non-UUID IDs byte-exact.
  private static func normalizeIDForMatch(_ raw: String) -> String {
    let bytes = Array(raw.utf8)
    guard bytes.count == 36 else { return raw }
    for i in 0..<36 {
      let b = bytes[i]
      if i == 8 || i == 13 || i == 18 || i == 23 {
        if b != 0x2D { return raw }
      } else {
        let isHex =
          (b >= 0x30 && b <= 0x39)
          || (b >= 0x41 && b <= 0x46)
          || (b >= 0x61 && b <= 0x66)
        if !isHex { return raw }
      }
    }
    return stringLowercased(raw)
  }

  /// Parses an RFC 8259 non-negative integer token (`0`, `1`, `42`, …), rejecting
  /// signs, decimals, exponents, leading zeros, non-digits, and `Int` overflow.
  private static func parseNonNegativeJSONInt(_ rawValue: String) -> Int? {
    let bytes = Array(rawValue.utf8)
    guard !bytes.isEmpty else { return nil }
    if bytes[0] == 48 {  // '0'
      return bytes.count == 1 ? 0 : nil
    }
    var value = 0
    for byte in bytes {
      guard byte >= 48 && byte <= 57 else { return nil }
      let digit = Int(byte - 48)
      let mul = value.multipliedReportingOverflow(by: 10)
      guard !mul.overflow else { return nil }
      let add = mul.partialValue.addingReportingOverflow(digit)
      guard !add.overflow else { return nil }
      value = add.partialValue
    }
    return value
  }
}

#if SERVER
  import CSSBuilder
  import DesignTokens
  import DOMBuilder
  import HTMLBuilder
  import WebComponents
  import WebTypes

  /// Read-only detail page for a single database table row.
  public struct TableRowDetailsView: HTMLContent {
    let tableName: String
    let columns: [String]
    let rowData: [String: String]
    let rowID: String
    let nullColumns: Set<String>
    public let rowVersion: String?
    let config: TableBrowserConfig

    /// - Parameters:
    ///   - tableName: Table name shown in the header.
    ///   - columns: Column order for display.
    ///   - rowData: Column → value map.
    ///   - rowID: Primary key value for this row.
    ///   - nullColumns: Columns whose database value is SQL `NULL` (distinct from `""`).
    ///   - rowVersion: Optimistic concurrency token attached to row deletion requests.
    ///   - config: Browser URLs and editability.
    public init(
      tableName: String,
      columns: [String],
      rowData: [String: String],
      rowID: String,
      nullColumns: Set<String> = [],
      rowVersion: String? = nil,
      config: TableBrowserConfig = TableBrowserConfig()
    ) {
      self.tableName = tableName
      self.columns = columns
      self.rowData = rowData
      self.rowID = rowID
      self.nullColumns = nullColumns
      self.rowVersion = rowVersion
      self.config = config
    }

    public func build() -> DOM.Node {
      return section {
        // Header
        header {
          div {
            h1 { tableName }
              .class("row-detail-title")

            p { "Row \(rowID)" }
              .class("row-detail-subtitle")
          }
          .class("row-detail-heading")

          // Action buttons (shown only when the table is editable and routed)
          if config.editable && !config.baseURL.isEmpty && !tableName.isEmpty && !rowID.isEmpty {
            let actions = div {
              ButtonView(
                label: "Edit", icon: IconView(icon: { s in PencilIconView(size: s) }, size: ButtonView.ButtonSize.large.labelIconSize),
                buttonColor: .gray,
                weight: .subtle,
                size: .large,
                url: "\(config.baseURL)/\(AdminPathEncoding.segment(tableName))/\(AdminPathEncoding.segment(rowID))/edit",
                class: "btn-edit-row"
              )

              ButtonView(
                label: "Delete", icon: IconView(icon: { s in Trash2IconView(size: s) }, size: ButtonView.ButtonSize.large.labelIconSize),
                buttonColor: .gray,
                weight: .subtle,
                size: .large,
                class: "btn-delete-row"
              )
            }
            .class("row-detail-actions")
            .data("table", tableName)
            .data("row-id", rowID)
            .data("base-url", config.baseURL)
            if let rowVersion, !rowVersion.isEmpty {
              actions.data("row-version", rowVersion)
            } else {
              actions
            }
          }
        }
        .class("row-detail-header")

        // Field list
        div {
          for column in columns {
            let isNull = nullColumns.contains(column)
            let value = rowData[column] ?? ""
            let isLong = value.count > 100
            let isJSON = value.hasPrefix("[") || value.hasPrefix("{")

            div {
              div { column }
                .class("row-detail-field-label")

              if isNull {
                span { "NULL" }
                  .class("row-detail-null")
              } else if value.isEmpty {
                span { "\"\"" }
                  .class("row-detail-empty")
              } else if isLong || isJSON {
                pre { value }
                  .class("row-detail-code")
              } else {
                span { value }
                  .class("row-detail-value")
              }
            }
            .class("row-detail-field")
          }
        }
        .class("row-detail-fields")
      }
      .class("table-row-details-view")
      .data("hydrate", "table-row-details")
      .style {
        selector("&") {
          display(.flex)
          flexDirection(.column)
          gap(spacing24)
        }
        // The actions wrap under the title on a phone.
        descendant(".row-detail-header") {
          display(.flex)
          flexWrap(.wrap)
          gap(spacing16)
          justifyContent(.spaceBetween)
          alignItems(.flexStart)
          paddingBlockEnd(spacing24)
          borderBlockEnd(borderWidthBase, .solid, borderColorSubtle)
        }
        descendant(".row-detail-heading") {
          display(.flex)
          flexDirection(.column)
          gap(spacing4)
          minWidth(0)
          overflowWrap(.anywhere)
        }
        descendant(".row-detail-title") {
          fontFamily(typographyFontMono)
          fontSize(fontSizeXXLarge24)
          color(colorBase)
          margin(0)
        }
        descendant(".row-detail-subtitle") {
          fontFamily(typographyFontMono)
          fontSize(fontSizeMedium16)
          color(colorSubtle)
          margin(0)
        }
        descendant(".row-detail-actions") {
          display(.flex)
          gap(spacing8)
        }
        descendant(".row-detail-fields") {
          display(.flex)
          flexDirection(.column)
        }
        // A long unbroken value (a migration's name, an id) wraps where it
        // must, so a phone never scrolls sideways.
        descendant(".row-detail-field") {
          display(.flex)
          flexDirection(.column)
          gap(spacing8)
          paddingBlock(spacing16)
          borderBlockEnd(borderWidthBase, .solid, borderColorSubtle)
          minWidth(0)
          overflowWrap(.anywhere)
        }
        descendant(".row-detail-field-label") {
          fontFamily(typographyFontMono)
          fontSize(fontSizeMedium16)
          fontWeight(fontWeightSemiBold)
          color(colorSubtle)
          textTransform(.uppercase)
          letterSpacing(px(0.5))
        }
        descendant(".row-detail-null") {
          fontFamily(typographyFontMono)
          fontSize(fontSizeMedium16)
          color(colorSubtle)
          fontStyle(.italic)
        }
        descendant(".row-detail-empty") {
          fontFamily(typographyFontMono)
          fontSize(fontSizeMedium16)
          color(colorSubtle)
        }
        descendant(".row-detail-value") {
          fontFamily(typographyFontMono)
          fontSize(fontSizeMedium16)
          color(colorBase)
          whiteSpace(.preWrap)
        }
        descendant(".row-detail-code") {
          margin(0)
          padding(spacing12)
          backgroundColor(backgroundColorNeutralSubtle)
          border(borderWidthBase, .solid, borderColorSubtle)
          borderRadius(borderRadiusBase)
          fontFamily(typographyFontMono)
          fontSize(fontSizeMedium16)
          lineHeight(lineHeightSmall22)
          whiteSpace(.preWrap)
          wordBreak(.breakAll)
          maxHeight(px(400))
          overflow(.auto)
        }
      }
    }
  }
#endif

#if CLIENT
  import DOMBuilder
  import HTMLBuilder
  import WebAPIs
  import WebTypes

  private class TableRowDetailInstance: @unchecked Sendable {
    private var container: DOM.Element
    private var tableName: String = ""
    private var rowID: String = ""
    private var rowVersion: String = ""
    private var baseURL: String = ""
    private var deleting: Bool = false

    init(container: DOM.Element) {
      self.container = container

      if let actions = container.querySelector(".row-detail-actions") {
        tableName = actions.getAttribute(data("table")) ?? ""
        rowID = actions.getAttribute(data("row-id")) ?? ""
        rowVersion = actions.getAttribute(data("row-version")) ?? ""
        baseURL = actions.getAttribute(data("base-url")) ?? ""
      }
      if stringIsEmpty(rowVersion) {
        rowVersion = container.closest(".admin-console-table-row-details-meta")?.getAttribute(data("row-version")) ?? ""
      }

      bindEvents()
    }

    private func bindEvents() {
      if let deleteBtn = container.querySelector(".btn-delete-row") {
        _ = window.addEventListener("pageshow") { [self] _ in
          self.deleting = false
          deleteBtn.removeAttribute("disabled")
          deleteBtn.removeAttribute("aria-disabled")
        }
        _ = deleteBtn.addEventListener(.click) { [self] (event: Event) in
          guard !self.deleting, !stringIsEmpty(self.baseURL), !stringIsEmpty(self.tableName), !stringIsEmpty(self.rowID) else {
            return
          }
          if window.confirm("Are you sure you want to delete this row?") {
            self.deleting = true
            deleteBtn.setAttribute("disabled", "disabled")
            deleteBtn.setAttribute("aria-disabled", "true")
            // A POST, never a link: a GET that deletes can be triggered from
            // another site, which the sign-in cookie (SameSite=Lax) follows.
            let tableURL = stringJoin(
              [self.baseURL, "/", AdminPathEncoding.segment(self.tableName)],
              separator: ""
            )
            let options = RequestInit(
              method: "POST",
              headers: [
                ("Accept", "application/json"),
                ("X-Requested-With", "fetch"),
                ("Content-Type", "application/json"),
              ],
              body: .text(AdminDeletePayload.encodeTargets([(id: self.rowID, rowVersion: self.rowVersion)]))
            )
            window.fetch(stringJoin([tableURL, "/delete"], separator: ""), options) { response in
              if AdminFetchResponseCheck.isDeleteRowsSuccess(
                status: response.status,
                body: response.text,
                requestedIDs: [self.rowID]
              ) {
                window.location.href = tableURL
              } else {
                self.deleting = false
                deleteBtn.removeAttribute("disabled")
                deleteBtn.removeAttribute("aria-disabled")
                if response.status == 401 || response.status == 403 {
                  window.alert("Authentication or MFA verification is required to delete this row (HTTP \(intToString(response.status))).")
                } else if response.status >= 200 && response.status < 300 {
                  window.alert("Could not delete row: unexpected server response (re-authenticate and try again).")
                } else {
                  window.alert("Could not delete row (HTTP \(intToString(response.status))).")
                }
              }
            }
          }
        }
      }
    }
  }

  /// Client hydration for ``TableRowDetailsView`` (e.g. copy / delete affordances).
  public class TableRowDetailHydration: @unchecked Sendable {
    public static nonisolated(unsafe) var instance: TableRowDetailHydration?
    private var instances: [TableRowDetailInstance] = []

    public init() {
      hydrateAll()
    }

    public static func hydrateIfPresent() {
      guard document.querySelector(".table-row-details-view") != nil else { return }
      if let instance {
        instance.hydrateAll()
      } else {
        instance = TableRowDetailHydration()
      }
    }

    private func hydrateAll() {
      let containers = document.querySelectorAll(".table-row-details-view")
      for container in containers {
        guard !container.hasAttribute("data-row-detail-hydrated") else { continue }
        container.setAttribute(data("row-detail-hydrated"), "true")
        let instance = TableRowDetailInstance(container: container)
        instances.append(instance)
      }
    }
  }
#endif
