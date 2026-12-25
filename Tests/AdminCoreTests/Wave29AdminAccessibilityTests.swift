import DOMBuilder
import Foundation
import HTMLBuilder
import WebTypes
import XCTest

@testable import AdminCore

/// Wave 29 WP-29A unit tests for Audit #35 findings #13, #25 (admin-core), and #28 (admin-core):
/// - #13: `TableBrowserView` `.selection-count` announces selection updates politely via `role="status"` + `aria-atomic="true"`
/// - #25: `RegisterView` aligns labels and placeholders verbatim (`Username`, `Email address`, `Password`) and places password guidance in `.field-help-text`
/// - #28: `TableBrowserView` and `UsersView` empty-state titles rely on `.table-empty-state-content` flex gap rather than bottom margins
final class Wave29AdminAccessibilityTests: XCTestCase {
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

  private func text(in node: DOM.Node) -> String {
    if let text = node as? DOM.Text { return text.content }
    if let fragment = node as? DOM.DocumentFragment {
      return fragment.children.map { text(in: $0) }.joined()
    }
    return (node as? DOM.Element)?.children.map { text(in: $0) }.joined() ?? ""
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

  // MARK: - #13 & #28: TableBrowserView live selection status and empty-title flex gap

  func testTableBrowserSelectionCountIsStatusLiveRegionAndEmptyTitleOmitsBottomMargin() throws {
    var builtNode: DOM.Node?
    let sheets = HTMLGlobalStyle.collecting {
      builtNode = TableBrowserView(
        tableName: "items",
        columns: ["id", "name"],
        rows: [
          TableRowData(cells: ["id": "row-1", "name": "Alpha"])
        ],
        totalCount: 1,
        config: TableBrowserConfig(editable: true)
      ).build()
    }.currentStyleSheets()

    let root = try XCTUnwrap(builtNode)
    let countEl = try XCTUnwrap(elements(in: root).first { hasClass("selection-count", in: $0) })
    XCTAssertEqual(countEl.tag, "span")
    XCTAssertEqual(text(in: countEl), "0 selected")
    XCTAssertEqual(attribute("role", in: countEl), "status")
    XCTAssertEqual(attribute("aria-atomic", in: countEl), "true")

    let css = sheets.map(\.css).joined(separator: "\n")
    let emptyTitleRule = try XCTUnwrap(
      cssRuleBody(for: ".table-browser-view .table-browser-empty-title", in: css),
      "Expected emitted CSS rule for .table-browser-empty-title"
    )
    XCTAssertFalse(
      emptyTitleRule.contains("margin-block-end"),
      "Expected .table-browser-empty-title to omit margin-block-end and rely on parent flex gap"
    )
    XCTAssertFalse(
      emptyTitleRule.contains("margin-bottom"),
      "Expected .table-browser-empty-title to omit margin-bottom and rely on parent flex gap"
    )
    XCTAssertFalse(
      emptyTitleRule.contains("margin:"),
      "Expected .table-browser-empty-title to omit margin shorthand"
    )
  }

  // MARK: - #28: UsersView empty-title relies on parent flex gap

  func testUsersViewEmptyTitleOmitsBottomMargin() throws {
    let sheets = HTMLGlobalStyle.collecting {
      _ = UsersView(users: []).build()
    }.currentStyleSheets()

    let css = sheets.map(\.css).joined(separator: "\n")
    let emptyTitleRule = try XCTUnwrap(
      cssRuleBody(for: ".users-view .users-empty-title", in: css),
      "Expected emitted CSS rule for .users-empty-title"
    )
    XCTAssertFalse(
      emptyTitleRule.contains("margin-bottom"),
      "Expected .users-empty-title to omit margin-bottom and rely on parent flex gap"
    )
    XCTAssertFalse(
      emptyTitleRule.contains("margin-block-end"),
      "Expected .users-empty-title to omit margin-block-end and rely on parent flex gap"
    )
    XCTAssertFalse(
      emptyTitleRule.contains("margin:"),
      "Expected .users-empty-title to omit margin shorthand"
    )
  }

  // MARK: - #25: RegisterView placeholders match labels verbatim; password guidance in help text

  func testRegisterViewPlaceholdersMatchLabelsVerbatimAndPasswordHelpTextIsRendered() throws {
    let root = RegisterView(token: "invite-token").build()
    let all = elements(in: root)

    let inputs = all.filter { $0.tag == "input" }
    XCTAssertEqual(inputs.count, 3)

    let labelsByFor = Dictionary(
      uniqueKeysWithValues: all
        .filter { $0.tag == "label" }
        .compactMap { label -> (String, String)? in
          guard let target = attribute("for", in: label) else { return nil }
          return (target, text(in: label))
        }
    )

    var observedByID: [String: String] = [:]
    for input in inputs {
      let id = try XCTUnwrap(attribute("id", in: input))
      let labelText = try XCTUnwrap(labelsByFor[id], "Missing <label for=\"\(id)\">")
      let placeholder = try XCTUnwrap(attribute("placeholder", in: input))
      XCTAssertEqual(
        placeholder,
        labelText,
        "Input #\(id) placeholder must match its label verbatim"
      )
      observedByID[id] = placeholder
    }

    XCTAssertEqual(
      observedByID,
      [
        "username": "Username",
        "email": "Email address",
        "password": "Password",
      ]
    )

    let helpTextEl = try XCTUnwrap(all.first { hasClass("field-help-text", in: $0) })
    XCTAssertEqual(attribute("id", in: helpTextEl), "password-help-text")
    XCTAssertEqual(text(in: helpTextEl), "Choose a strong password.")

    let passwordInput = try XCTUnwrap(inputs.first { attribute("id", in: $0) == "password" })
    XCTAssertEqual(attribute("aria-describedby", in: passwordInput), "password-help-text")
  }
}
