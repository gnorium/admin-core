import DOMBuilder
import Foundation
import HTMLBuilder
import WebTypes
import XCTest

@testable import AdminCore

/// Wave 59 **WP-59A** regression tests covering `F98`, `F100`, and `F101`
/// on `AdminCore.TableBrowserView`.
final class Wave59TableBrowserMaskedPKTests: XCTestCase {
  override func setUp() {
    super.setUp()
    Configuration.shared = Configuration(baseRoute: "/admin-console")
  }

  override func tearDown() {
    Configuration.shared = Configuration(baseRoute: "/admin-console")
    super.tearDown()
  }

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

  // MARK: - F101: Masked primary key suppresses links, selection, and mutation forms

  func testMaskedPrimaryKeySuppressesDetailLinksSelectionAndDeleteForm() throws {
    let view = TableBrowserView(
      tableName: "sponsor_checkout_rate_limits",
      columns: ["bucket", "attempts"],
      rows: [
        TableRowData(cells: ["bucket": "[redacted]", "attempts": "3"]),
        TableRowData(cells: ["bucket": "[redacted]", "attempts": "7"]),
      ],
      totalCount: 2,
      currentPage: 1,
      totalPages: 1,
      config: TableBrowserConfig(editable: true, primaryKey: "bucket", primaryKeyMasked: true)
    )

    let all = elements(in: view.build())
    let root = try XCTUnwrap(all.first { hasClass("table-browser-view", in: $0) })
    XCTAssertEqual(attribute("data-primary-key-masked", in: root), "true")

    // Zero detail links (no `[redacted]` hrefs).
    let links = all.filter { $0.tag == "a" }.compactMap { attribute("href", in: $0) }
    XCTAssertTrue(links.isEmpty)

    // Rows explicitly marked non-actionable with data-row-id stripped.
    let tbody = try XCTUnwrap(all.first { $0.tag == "tbody" })
    let bodyRows = elements(in: tbody).filter { $0.tag == "tr" }
    XCTAssertEqual(bodyRows.count, 2)
    for row in bodyRows {
      XCTAssertEqual(attribute("data-row-actionable", in: row), "false")
      XCTAssertNil(attribute("data-row-id", in: row))
      XCTAssertNil(attribute("data-url", in: row))
    }

    // Selection inputs, action toolbar, and delete form omitted.
    XCTAssertTrue(all.filter { $0.tag == "input" && attribute("name", in: $0) == "row-selection" }.isEmpty)
    XCTAssertTrue(all.filter { hasClass("table-action-toolbar", in: $0) }.isEmpty)
    XCTAssertTrue(all.filter { hasClass("table-browser-delete-form", in: $0) }.isEmpty)
  }

  func testPerRowActionableFalseAndNullPrimaryKeySuppressControlsOnlyForAffectedRows() throws {
    let view = TableBrowserView(
      tableName: "mixed_rows",
      columns: ["id", "name"],
      rows: [
        TableRowData(cells: ["id": "row-1", "name": "ok"], rowVersion: "ver-1", actionable: true),
        TableRowData(cells: ["id": "row-2", "name": "locked"], rowVersion: "ver-2", actionable: false),
        TableRowData(cells: ["id": "NULL", "name": "null-pk"], nullColumns: ["id"], actionable: true),
      ],
      totalCount: 3,
      currentPage: 1,
      totalPages: 1,
      config: TableBrowserConfig(editable: true, primaryKey: "id", primaryKeyMasked: false)
    )

    let all = elements(in: view.build())
    let tbody = try XCTUnwrap(all.first { $0.tag == "tbody" })
    let bodyRows = elements(in: tbody).filter { $0.tag == "tr" }
    XCTAssertEqual(bodyRows.count, 3)

    // Row 1 is actionable with version token and detail link.
    XCTAssertEqual(attribute("data-row-version", in: bodyRows[0]), "ver-1")
    XCTAssertNil(attribute("data-row-actionable", in: bodyRows[0]))
    XCTAssertEqual(attribute("data-url", in: bodyRows[0]), "/admin-console/database/mixed_rows/row-1")
    XCTAssertEqual(elements(in: bodyRows[0]).filter { $0.tag == "input" && attribute("name", in: $0) == "row-selection" }.count, 1)

    // Row 2 and row 3 are non-actionable with no selection checkbox or detail link.
    for row in [bodyRows[1], bodyRows[2]] {
      XCTAssertEqual(attribute("data-row-actionable", in: row), "false")
      XCTAssertNil(attribute("data-url", in: row))
      XCTAssertNil(attribute("data-row-id", in: row))
      XCTAssertNil(attribute("data-row-version", in: row))
      XCTAssertTrue(elements(in: row).filter { $0.tag == "input" && attribute("name", in: $0) == "row-selection" }.isEmpty)
    }

    // F98: delete form carries JSON targets input rather than bare IDs.
    let targetsInput = all.first { $0.tag == "input" && attribute("name", in: $0) == "targets" }
    XCTAssertNotNil(targetsInput)
    XCTAssertTrue(hasClass("table-browser-delete-targets", in: targetsInput!))
    XCTAssertNil(all.first { $0.tag == "input" && attribute("name", in: $0) == "ids" })
  }

  // MARK: - F100: Distinct cell states for SQL NULL, literal "NULL", truncated, and redacted

  func testDistinctCellStatesForNullLiteralTruncatedAndRedactedValues() throws {
    let view = TableBrowserView(
      tableName: "audit_sample",
      columns: ["id", "sql_null", "literal_null", "long_text", "secret"],
      rows: [
        TableRowData(
          cells: [
            "id": "r1",
            "sql_null": "NULL",
            "literal_null": "NULL",
            "long_text": "abc...",
            "secret": "[redacted]",
          ],
          rowVersion: "v1",
          nullColumns: ["sql_null"],
          truncatedColumns: ["long_text"]
        )
      ],
      totalCount: 1,
      currentPage: 1,
      totalPages: 1
    )

    let all = elements(in: view.build())
    let states = all.compactMap { attribute("data-cell-state", in: $0) }
    XCTAssertTrue(states.contains("null"))
    XCTAssertTrue(states.contains("literal"))
    XCTAssertTrue(states.contains("truncated"))
    XCTAssertTrue(states.contains("redacted"))
  }
}
