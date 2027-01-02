import DOMBuilder
import Foundation
import HTMLBuilder
import WebTypes
import XCTest

@testable import AdminCore

/// Accessibility, clipboard feedback, and mobile reflow unit tests for `admin-core`:
/// - `CopyableCodeView` status live region and completion-gated feedback (`RecoveryCodesView`, `SetupMFAView`)
/// - `UsersView` `.users-stats` auto-fit grid with `min-inline-size: 0` for 320px reflow
/// - `UsersView` & `TableBrowserView` row-selection accessible labels, `data-row-label`, and single-row confirmations
/// - `TableRowEditorView` column-scoped `"Set <column> to NULL"` checkbox labels with visually hidden column segment
/// - `AdminSidebarView` `aria-labelledby="admin-sidebar-heading"` and `AdminCoreNavbarView` `aria-label` landmarks
final class AdminA11yClipboardAndMobileTests: XCTestCase {
  private func elements(in node: DOM.Node) -> [DOM.Element] {
    if let fragment = node as? DOM.DocumentFragment {
      return fragment.children.flatMap { elements(in: $0) }
    }
    guard let element = node as? DOM.Element else { return [] }
    return [element] + element.children.flatMap { elements(in: $0) }
  }

  private func attribute(_ name: String, in element: DOM.Element) -> String? {
    element.attributes.first(where: { $0.0 == name })?.1
  }

  private func hasClass(_ className: String, in element: DOM.Element) -> Bool {
    guard let classes = attribute("class", in: element) else { return false }
    return classes.split(whereSeparator: \.isWhitespace).contains(Substring(className))
  }

  private func text(in node: DOM.Node, excludingClass excludedClass: String? = nil) -> String {
    if let text = node as? DOM.Text { return text.content }
    if let fragment = node as? DOM.DocumentFragment {
      return fragment.children.map { text(in: $0, excludingClass: excludedClass) }.joined()
    }
    guard let element = node as? DOM.Element else { return "" }
    if let excludedClass, hasClass(excludedClass, in: element) {
      return ""
    }
    return element.children.map { text(in: $0, excludingClass: excludedClass) }.joined()
  }

  private func cssRuleBody(for selector: String, in css: String) -> String? {
    let prefix = "\(selector) {"
    guard let start = css.range(of: prefix)?.upperBound,
      let end = css[start...].firstIndex(of: "}")
    else {
      return nil
    }
    return String(css[start..<end])
  }

  // MARK: - CopyableCodeView status region & clipboard completion feedback

  func testCopyableCodeViewRendersPoliteStatusRegionAndVisuallyHiddenCSS() throws {
    var builtNode: DOM.Node?
    let sheets = HTMLGlobalStyle.collecting {
      builtNode = CopyableCodeView("ABCD-EFGH", copyLabel: "Copy recovery codes").build()
    }.currentStyleSheets()

    let root = try XCTUnwrap(builtNode)
    let all = elements(in: root)

    let button = try XCTUnwrap(all.first { hasClass("copyable-code-copy", in: $0) })
    XCTAssertEqual(attribute("data-copied", in: button), "false")
    XCTAssertEqual(attribute("data-copy-label", in: button), "Copy recovery codes")
    XCTAssertEqual(attribute("aria-label", in: button), "Copy recovery codes")

    let status = try XCTUnwrap(all.first { hasClass("copyable-code-status", in: $0) })
    XCTAssertEqual(status.tag, "span")
    XCTAssertEqual(attribute("role", in: status), "status")
    XCTAssertEqual(attribute("aria-live", in: status), "polite")

    let css = sheets.map(\.css).joined(separator: "\n")
    let statusRule = try XCTUnwrap(
      cssRuleBody(for: ".copyable-code-view .copyable-code-status", in: css),
      "Expected visually-hidden CSS rule for .copyable-code-status"
    )
    XCTAssertTrue(statusRule.contains("position: absolute"))
    XCTAssertTrue(statusRule.contains("width: 1px"))
    XCTAssertTrue(statusRule.contains("height: 1px"))
    XCTAssertTrue(statusRule.contains("overflow: hidden"))
    XCTAssertTrue(statusRule.contains("clip: rect("))
  }

  func testCopyableCodeFeedbackDistinguishesSuccessAndFailure() {
    let succeeded = CopyableCodeFeedback.state(success: true, defaultLabel: "Copy secret")
    XCTAssertTrue(succeeded.copied)
    XCTAssertEqual(succeeded.ariaLabel, "Copied")
    XCTAssertEqual(succeeded.announcement, "Copied.")
    XCTAssertFalse(succeeded.shouldSelectText)

    let selected = CopyableCodeFeedback.state(
      success: false,
      selectionSucceeded: true,
      defaultLabel: "Copy secret"
    )
    XCTAssertFalse(selected.copied)
    XCTAssertEqual(selected.ariaLabel, "Copy secret")
    XCTAssertEqual(
      selected.announcement,
      "Could not copy automatically. Text selected to copy manually."
    )
    XCTAssertTrue(selected.shouldSelectText)

    let failed = CopyableCodeFeedback.state(
      success: false,
      selectionSucceeded: false,
      defaultLabel: "Copy secret"
    )
    XCTAssertFalse(failed.copied)
    XCTAssertEqual(failed.ariaLabel, "Copy secret")
    XCTAssertEqual(failed.announcement, "Could not copy or select text.")
    XCTAssertTrue(failed.shouldSelectText)
  }

  func testSetupMFAAndRecoveryCodesInheritCopyableCodeStatusRegion() throws {
    let mfaRoot = SetupMFAView(
      secret: "JBSWY3DPEHPK3PXP",
      otpauthURL: "otpauth://totp/Gnorium:alice?secret=JBSWY3DPEHPK3PXP"
    ).build()
    let mfaStatus = try XCTUnwrap(
      elements(in: mfaRoot).first { hasClass("copyable-code-status", in: $0) }
    )
    XCTAssertEqual(attribute("role", in: mfaStatus), "status")
    XCTAssertEqual(attribute("aria-live", in: mfaStatus), "polite")

    let recoveryRoot = RecoveryCodesView(
      username: "alice",
      codes: ["AAAA-BBBB", "CCCC-DDDD"],
      continueURL: "/account"
    ).build()
    let recoveryStatus = try XCTUnwrap(
      elements(in: recoveryRoot).first { hasClass("copyable-code-status", in: $0) }
    )
    XCTAssertEqual(attribute("role", in: recoveryStatus), "status")
    XCTAssertEqual(attribute("aria-live", in: recoveryStatus), "polite")
  }

  // MARK: - UsersView .users-stats auto-fit grid for 320px reflow

  func testUsersViewStatsUseAutoFitGridWithMinInlineSizeZero() throws {
    let sheets = HTMLGlobalStyle.collecting {
      _ = UsersView(
        users: [UserRow(id: "u-1", username: "jane", role: "Admin", status: "Active")],
        stats: UserStats(total: 1200, admins: 4, active: 1180)
      ).build()
    }.currentStyleSheets()

    let css = sheets.map(\.css).joined(separator: "\n")
    let statsRule = try XCTUnwrap(
      cssRuleBody(for: ".users-view .users-stats", in: css),
      "Expected CSS rule for .users-view .users-stats"
    )
    XCTAssertTrue(statsRule.contains("display: grid"))
    XCTAssertFalse(statsRule.contains("display: flex"))
    XCTAssertTrue(
      statsRule.contains("grid-template-columns: repeat(auto-fit, minmax(min(100%, 112px), 1fr))"),
      "Expected auto-fit 112px shrinkable grid tracks, got: \(statsRule)"
    )
    XCTAssertTrue(statsRule.contains("gap: var(--spacing-16)"))
    XCTAssertTrue(statsRule.contains("min-inline-size: 0"))

    let statCardRule = try XCTUnwrap(
      cssRuleBody(for: ".users-view .users-stat", in: css),
      "Expected CSS rule for .users-view .users-stat"
    )
    XCTAssertTrue(statCardRule.contains("min-inline-size: 0"))
    XCTAssertTrue(statCardRule.contains("padding: var(--spacing-16)"))
  }

  // MARK: - Row identity in UsersView & TableBrowserView selection and confirmations

  func testUsersViewRendersDistinctSelectionLabelsAndRowLabels() throws {
    let root = UsersView(
      users: [
        UserRow(id: "u-1", username: "jane", role: "Admin", status: "Active"),
        UserRow(id: "u-2", username: "bob", role: "User", status: "Active"),
        UserRow(id: "u-3", username: "", role: "User", status: "Inactive"),
      ]
    ).build()

    let all = elements(in: root)
    let labelsByFor = Dictionary(
      uniqueKeysWithValues: all
        .filter { $0.tag == "label" }
        .compactMap { label -> (String, String)? in
          guard let target = attribute("for", in: label) else { return nil }
          return (target, text(in: label))
        }
    )

    let checkboxes = all.filter {
      $0.tag == "input" && attribute("name", in: $0) == "row-selection"
    }
    XCTAssertEqual(checkboxes.count, 3)

    let resolvedLabels = try checkboxes.map { input -> String in
      let id = try XCTUnwrap(attribute("id", in: input))
      return try XCTUnwrap(labelsByFor[id], "Missing <label for=\"\(id)\">")
    }
    XCTAssertEqual(
      resolvedLabels,
      ["Select user jane", "Select user bob", "Select user u-3"]
    )

    let tbody = try XCTUnwrap(all.first { $0.tag == "tbody" })
    let rows = tbody.children.compactMap { $0 as? DOM.Element }.filter { $0.tag == "tr" }
    XCTAssertEqual(rows.count, 3)
    XCTAssertEqual(attribute("data-row-label", in: rows[0]), "jane")
    XCTAssertEqual(attribute("data-row-label", in: rows[1]), "bob")
    XCTAssertEqual(attribute("data-row-label", in: rows[2]), "")
  }

  func testUsersBulkActionConfirmationIncludesSingleUserIdentity() {
    XCTAssertEqual(
      UsersBulkActionPrompt.confirmation(
        actionLabel: "Suspend",
        selectedCount: 1,
        singleRowLabel: "jane"
      ),
      "Suspend user @jane?"
    )
    XCTAssertEqual(
      UsersBulkActionPrompt.confirmation(
        actionLabel: "Ban",
        selectedCount: 1,
        singleRowLabel: "  alice  "
      ),
      "Ban user @alice?"
    )
    XCTAssertEqual(
      UsersBulkActionPrompt.confirmation(
        actionLabel: "Ban",
        selectedCount: 1,
        singleRowLabel: ""
      ),
      "Ban 1 selected user?"
    )
    XCTAssertEqual(
      UsersBulkActionPrompt.confirmation(
        actionLabel: "Ban",
        selectedCount: 1,
        singleRowLabel: nil
      ),
      "Ban 1 selected user?"
    )
    XCTAssertEqual(
      UsersBulkActionPrompt.confirmation(
        actionLabel: "Suspend",
        selectedCount: 3,
        singleRowLabel: "jane"
      ),
      "Suspend 3 selected users?"
    )
  }

  func testTableBrowserViewRendersDistinctRowSelectionLabelsAndDeletePrompt() throws {
    let root = TableBrowserView(
      tableName: "articles",
      columns: ["id", "title"],
      rows: [
        TableRowData(cells: ["id": "row-101", "title": "First"]),
        TableRowData(cells: ["id": "row-202", "title": "Second"]),
      ],
      totalCount: 2,
      config: TableBrowserConfig(editable: true)
    ).build()

    let all = elements(in: root)
    let labelsByFor = Dictionary(
      uniqueKeysWithValues: all
        .filter { $0.tag == "label" }
        .compactMap { label -> (String, String)? in
          guard let target = attribute("for", in: label) else { return nil }
          return (target, text(in: label))
        }
    )

    let checkboxes = all.filter {
      $0.tag == "input" && attribute("name", in: $0) == "row-selection"
    }
    XCTAssertEqual(checkboxes.count, 2)

    let resolvedLabels = try checkboxes.map { input -> String in
      let id = try XCTUnwrap(attribute("id", in: input))
      return try XCTUnwrap(labelsByFor[id], "Missing <label for=\"\(id)\">")
    }
    XCTAssertEqual(resolvedLabels, ["Select row row-101", "Select row row-202"])

    let tbody = try XCTUnwrap(all.first { $0.tag == "tbody" })
    let rows = tbody.children.compactMap { $0 as? DOM.Element }.filter { $0.tag == "tr" }
    XCTAssertEqual(rows.count, 2)
    XCTAssertEqual(attribute("data-row-label", in: rows[0]), "row-101")
    XCTAssertEqual(attribute("data-row-label", in: rows[1]), "row-202")

    XCTAssertEqual(
      TableBrowserDeletePrompt.title(selectedCount: 1, singleRowLabel: "row-101"),
      "Delete row row-101?"
    )
    XCTAssertEqual(
      TableBrowserDeletePrompt.title(selectedCount: 1, singleRowLabel: ""),
      "Delete 1 row?"
    )
    XCTAssertEqual(
      TableBrowserDeletePrompt.title(selectedCount: 1, singleRowLabel: nil),
      "Delete 1 row?"
    )
    XCTAssertEqual(
      TableBrowserDeletePrompt.title(selectedCount: 4, singleRowLabel: "row-101"),
      "Delete 4 rows?"
    )
  }

  // MARK: - Column-scoped "Set <column> to NULL" labels in TableRowEditorView

  func testTableRowEditorNullableCheckboxesIncludeColumnNameInAccessibleLabel() throws {
    var builtNode: DOM.Node?
    let sheets = HTMLGlobalStyle.collecting {
      builtNode = TableRowEditorView(
        tableName: "editions",
        columns: ["id", "publisher", "notes"],
        rowData: [
          "id": "ed-1",
          "publisher": "Clarendon Press",
          "notes": "",
        ],
        rowID: "ed-1",
        nullColumns: ["notes"],
        nullableColumns: ["publisher", "notes"]
      ).build()
    }.currentStyleSheets()

    let root = try XCTUnwrap(builtNode)
    let all = elements(in: root)
    let labelsByFor = Dictionary(
      uniqueKeysWithValues: all
        .filter { $0.tag == "label" }
        .compactMap { label -> (String, DOM.Element)? in
          guard let target = attribute("for", in: label) else { return nil }
          return (target, label)
        }
    )

    for column in ["publisher", "notes"] {
      let checkbox = try XCTUnwrap(
        all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.nullKey(column) }
      )
      let checkboxID = try XCTUnwrap(attribute("id", in: checkbox))
      let labelEl = try XCTUnwrap(labelsByFor[checkboxID], "Missing <label for=\"\(checkboxID)\">")

      XCTAssertEqual(text(in: labelEl), "Set \(column) to NULL")
      XCTAssertEqual(
        text(in: labelEl, excludingClass: "table-editor-null-column"),
        "Set NULL"
      )

      let hiddenSegment = try XCTUnwrap(
        elements(in: labelEl).first { hasClass("table-editor-null-column", in: $0) }
      )
      XCTAssertEqual(text(in: hiddenSegment), "\(column) to ")
    }

    let css = sheets.map(\.css).joined(separator: "\n")
    let hiddenRule = try XCTUnwrap(
      cssRuleBody(for: ".table-row-editor-view .table-editor-null-column", in: css),
      "Expected visually-hidden CSS rule for .table-editor-null-column"
    )
    XCTAssertTrue(hiddenRule.contains("position: absolute"))
    XCTAssertTrue(hiddenRule.contains("width: 1px"))
    XCTAssertTrue(hiddenRule.contains("height: 1px"))
    XCTAssertTrue(hiddenRule.contains("overflow: hidden"))
    XCTAssertTrue(hiddenRule.contains("clip: rect("))
  }

  // MARK: - AdminSidebarView and AdminCoreNavbarView landmarks

  func testAdminSidebarAndNavbarExposeDistinctAccessibleNavLandmarks() throws {
    let sidebarRoot = AdminSidebarView().build()
    let sidebarElements = elements(in: sidebarRoot)
    let sidebarNav = try XCTUnwrap(sidebarElements.first { $0.tag == "nav" })
    XCTAssertEqual(attribute("aria-labelledby", in: sidebarNav), "admin-sidebar-heading")

    let sidebarHeading = try XCTUnwrap(
      sidebarElements.first { $0.tag == "h2" && attribute("id", in: $0) == "admin-sidebar-heading" }
    )
    XCTAssertTrue(hasClass("sidebar-title", in: sidebarHeading))
    XCTAssertTrue(text(in: sidebarHeading).contains("Admin Console"))

    let navbarRoot = AdminCoreNavbarView(username: "alice").build()
    let navbarRootEl = try XCTUnwrap(navbarRoot as? DOM.Element)
    XCTAssertTrue(hasClass("admin-core-navbar-view", in: navbarRootEl))
    let navbarElements = elements(in: navbarRoot)
    let navbarNav = try XCTUnwrap(navbarElements.first { $0.tag == "nav" })
    XCTAssertTrue(hasClass("admin-core-navbar-nav", in: navbarNav))
    XCTAssertEqual(attribute("aria-label", in: navbarNav), "Admin navigation")
  }
}
