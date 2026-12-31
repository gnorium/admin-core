import DOMBuilder
import Foundation
import HTMLBuilder
import WebTypes
import XCTest

@testable import AdminCore

/// Unit tests for `Registry` locking and `AdminPathEncoding` contract:
/// - `Registry.register(_:)` constructs `AnyModelAdmin` before acquiring its lock so
///   `ModelAdmin` getters that query `Registry.shared` never self-deadlock.
/// - `AdminPathEncoding` applies a reversible tilde-prefix dot-segment bijection shared
///   across server views and client hydration so primary keys like `"."` and `".."` never
///   normalize to parent/sibling routes.
final class RegistryAndPathEncodingTests: XCTestCase {
  override func setUp() {
    super.setUp()
    Registry.shared.clear()
  }

  override func tearDown() {
    Registry.shared.clear()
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

  // MARK: - #29: Re-entrancy-safe Registry.register(_:)

  private struct AuthorAdmin: ModelAdmin {
    let modelName = "Author"
    let modelNamePlural = "Authors"
    let urlPath = "authors"
    let listFields = ["name"]
    var editFields: [FieldConfig] {
      [.text("name", label: "Name", required: true)]
    }
  }

  private struct BookAdmin: ModelAdmin {
    let modelName = "Book"
    let modelNamePlural = "Books"
    let urlPath = "books"
    let listFields = ["title"]
    var editFields: [FieldConfig] {
      var fields: [FieldConfig] = [.text("title", label: "Title", required: true)]
      // Querying Registry.shared inside a ModelAdmin getter used to deadlock
      // because Registry.register held a non-recursive NSLock across AnyModelAdmin(admin).
      let hasAuthors = Registry.shared.isRegistered("authors")
      let existingCount = Registry.shared.allAdmins().count
      let authorAdmin = Registry.shared.admin(for: "authors")
      if hasAuthors && existingCount >= 1 && authorAdmin != nil {
        fields.append(.text("author_id", label: "Author", required: false))
      }
      return fields
    }
  }

  private struct SelfRegisteringDependentAdmin: ModelAdmin {
    let modelName = "Review"
    let modelNamePlural = "Reviews"
    let urlPath = "reviews"
    let listFields = ["summary"]
    var editFields: [FieldConfig] {
      if !Registry.shared.isRegistered("authors") {
        Registry.shared.register(AuthorAdmin())
      }
      var fields: [FieldConfig] = [.text("summary", label: "Summary", required: true)]
      if Registry.shared.isRegistered("authors") {
        fields.append(.text("author_id", label: "Author", required: false))
      }
      return fields
    }
  }

  func testRegistryRegisterDoesNotDeadlockWhenModelAdminQueriesRegistry() throws {
    Registry.shared.register(AuthorAdmin())
    Registry.shared.register(BookAdmin())

    XCTAssertTrue(Registry.shared.isRegistered("authors"))
    XCTAssertTrue(Registry.shared.isRegistered("books"))

    let all = Registry.shared.allAdmins()
    XCTAssertEqual(all.map(\.urlPath), ["authors", "books"])

    let book = try XCTUnwrap(Registry.shared.admin(for: "books"))
    XCTAssertEqual(book.editFields.map(\.name), ["title", "author_id"])
  }

  func testRegistryRegisterAllowsNestedRegistrationFromGetterWithoutDeadlock() throws {
    Registry.shared.register(SelfRegisteringDependentAdmin())

    XCTAssertTrue(Registry.shared.isRegistered("authors"))
    XCTAssertTrue(Registry.shared.isRegistered("reviews"))

    let review = try XCTUnwrap(Registry.shared.admin(for: "reviews"))
    XCTAssertEqual(review.editFields.map(\.name), ["summary", "author_id"])
  }

  // MARK: - #30: Reversible dot-segment AdminPathEncoding & TableBrowserView URLs

  func testAdminPathEncodingDotSegmentBijection() {
    // Dot-segments and tilde-prefixed dot-segments prepend one '~'.
    XCTAssertEqual(AdminPathEncoding.segment("."), "~.")
    XCTAssertEqual(AdminPathEncoding.segment(".."), "~..")
    XCTAssertEqual(AdminPathEncoding.segment("~."), "~~.")
    XCTAssertEqual(AdminPathEncoding.segment("~.."), "~~..")
    XCTAssertEqual(AdminPathEncoding.segment("~~."), "~~~.")
    XCTAssertEqual(AdminPathEncoding.segment("~~.."), "~~~..")

    // Non-dot-segment strings containing '.' or '~' are not over-escaped.
    XCTAssertEqual(AdminPathEncoding.segment("..."), "...")
    XCTAssertEqual(AdminPathEncoding.segment("~"), "~")
    XCTAssertEqual(AdminPathEncoding.segment("~..."), "~...")
    XCTAssertEqual(AdminPathEncoding.segment(".hidden"), ".hidden")
    XCTAssertEqual(AdminPathEncoding.segment("..a"), "..a")
    XCTAssertEqual(AdminPathEncoding.segment("a."), "a.")
    XCTAssertEqual(AdminPathEncoding.segment("~a"), "~a")
    XCTAssertEqual(AdminPathEncoding.segment(""), "")

    // unescapeDotSegment reverses '~+' + ('.' | '..') without decoding '%'.
    XCTAssertEqual(AdminPathEncoding.unescapeDotSegment("~."), ".")
    XCTAssertEqual(AdminPathEncoding.unescapeDotSegment("~.."), "..")
    XCTAssertEqual(AdminPathEncoding.unescapeDotSegment("~~."), "~.")
    XCTAssertEqual(AdminPathEncoding.unescapeDotSegment("~~.."), "~..")
    XCTAssertEqual(AdminPathEncoding.unescapeDotSegment("~~~.."), "~~..")
    XCTAssertEqual(AdminPathEncoding.unescapeDotSegment("."), ".")
    XCTAssertEqual(AdminPathEncoding.unescapeDotSegment(".."), "..")
    XCTAssertEqual(AdminPathEncoding.unescapeDotSegment("..."), "...")
    XCTAssertEqual(AdminPathEncoding.unescapeDotSegment("~"), "~")
    XCTAssertEqual(AdminPathEncoding.unescapeDotSegment("~..."), "~...")
    XCTAssertEqual(AdminPathEncoding.unescapeDotSegment("100%"), "100%")
    XCTAssertEqual(AdminPathEncoding.unescapeDotSegment("100%25"), "100%25")
  }

  func testAdminPathEncodingRoundTripsAcrossSpecialAndNormalIdentifiers() throws {
    // Preserve exact encodings expected by existing callers/tests.
    XCTAssertEqual(AdminPathEncoding.segment("row-alpha"), "row-alpha")
    XCTAssertEqual(AdminPathEncoding.segment("A/B 1"), "A%2FB%201")
    XCTAssertEqual(AdminPathEncoding.segment("row/1 a?x"), "row%2F1%20a%3Fx")
    XCTAssertEqual(AdminPathEncoding.segment("usr/42 a"), "usr%2F42%20a")
    XCTAssertEqual(AdminPathEncoding.segment("100%"), "100%25")

    let samples = [
      "",
      ".",
      "..",
      "~.",
      "~..",
      "~~.",
      "~~..",
      "...",
      "~",
      "~...",
      ".env",
      "100%",
      "100%25",
      "%2E",
      "%2E%2E",
      "A/B 1",
      "row/1 a?x",
      "usr/42 a",
      "row-alpha",
      "a#b?c&d=e+f",
      "550e8400-e29b-41d4-a716-446655440000",
      "café",
      "लंगर",
      "~./slash",
      "../parent",
    ]

    for raw in samples {
      let encoded = AdminPathEncoding.segment(raw)
      XCTAssertNotEqual(encoded, ".", "segment(\(raw)) must never emit bare '.'")
      XCTAssertNotEqual(encoded, "..", "segment(\(raw)) must never emit bare '..'")
      XCTAssertFalse(encoded.contains("/"), "segment(\(raw)) must escape '/'")
      XCTAssertFalse(encoded.contains("?"), "segment(\(raw)) must escape '?'")
      XCTAssertFalse(encoded.contains("#"), "segment(\(raw)) must escape '#'")
      XCTAssertFalse(encoded.contains(" "), "segment(\(raw)) must escape spaces")

      // Direct decodeSegment round-trip.
      XCTAssertEqual(
        AdminPathEncoding.decodeSegment(encoded),
        raw,
        "decodeSegment(segment(\(raw))) must round-trip"
      )

      // Simulated Vapor route pipeline: single percent-decode followed by unescapeDotSegment.
      let vaporDecoded = try XCTUnwrap(encoded.removingPercentEncoding)
      XCTAssertEqual(
        AdminPathEncoding.unescapeDotSegment(vaporDecoded),
        raw,
        "unescapeDotSegment(vaporDecode(segment(\(raw)))) must round-trip without double-decoding"
      )
    }

    // Legacy percent-encoded dot-segments, malformed '%' escapes, and invalid UTF-8.
    XCTAssertEqual(AdminPathEncoding.decodeSegment("%2E"), ".")
    XCTAssertEqual(AdminPathEncoding.decodeSegment("%2E%2E"), "..")
    XCTAssertEqual(AdminPathEncoding.decodeSegment("%7E."), ".")
    XCTAssertEqual(AdminPathEncoding.decodeSegment("~%2E"), ".")
    XCTAssertEqual(AdminPathEncoding.decodeSegment("bad%ZZ"), "bad%ZZ")
    XCTAssertEqual(AdminPathEncoding.decodeSegment("tail%2"), "tail%2")
    XCTAssertEqual(AdminPathEncoding.decodeSegment("%FF%FE"), "%FF%FE")
  }

  func testTableBrowserViewEscapesDotSegmentPrimaryKeysInRowDetailURLs() throws {
    let view = TableBrowserView(
      tableName: "books",
      columns: ["id", "title"],
      rows: [
        TableRowData(cells: ["id": ".", "title": "Dot"]),
        TableRowData(cells: ["id": "..", "title": "DotDot"]),
        TableRowData(cells: ["id": "~..", "title": "TildeDotDot"]),
      ],
      totalCount: 3,
      config: TableBrowserConfig(baseURL: "/admin", editable: true)
    )

    let root = view.build()
    let tbody = try XCTUnwrap(elements(in: root).first { $0.tag == "tbody" })
    let rows = tbody.children.compactMap { $0 as? DOM.Element }.filter { $0.tag == "tr" }
    XCTAssertEqual(rows.count, 3)

    let expected: [(rawID: String, url: String)] = [
      (".", "/admin/books/~."),
      ("..", "/admin/books/~.."),
      ("~..", "/admin/books/~~.."),
    ]

    for (index, item) in expected.enumerated() {
      let row = rows[index]
      XCTAssertEqual(attribute("data-row-id", in: row), item.rawID)
      XCTAssertEqual(attribute("data-url", in: row), item.url)
      let link = try XCTUnwrap(elements(in: row).first { $0.tag == "a" })
      XCTAssertEqual(attribute("href", in: link), item.url)
    }

    // Also verify TableRowDetailsView & TableRowEditorView inherit dot-segment escaping.
    let detailsRoot = TableRowDetailsView(
      tableName: "books",
      columns: ["id", "title"],
      rowData: ["id": "..", "title": "DotDot"],
      rowID: "..",
      config: TableBrowserConfig(baseURL: "/admin", editable: true)
    ).build()
    let editLink = try XCTUnwrap(elements(in: detailsRoot).first { $0.tag == "a" })
    XCTAssertEqual(attribute("href", in: editLink), "/admin/books/~../edit")

    let editorRoot = TableRowEditorView(
      tableName: "books",
      columns: ["id", "title"],
      rowData: ["id": "..", "title": "DotDot"],
      rowID: "..",
      config: TableBrowserConfig(baseURL: "/admin", editable: true)
    ).build()
    let editorForm = try XCTUnwrap(elements(in: editorRoot).first { $0.tag == "form" })
    XCTAssertEqual(attribute("action", in: editorForm), "/admin/books/~..")
  }

  func testAdminPathEncodingNormalizesBaseURLAndJoinsWithoutProtocolRelativeDoubleSlash() {
    XCTAssertEqual(AdminPathEncoding.normalizedBaseURL(""), "")
    XCTAssertEqual(AdminPathEncoding.normalizedBaseURL("   \t\n "), "")
    XCTAssertEqual(AdminPathEncoding.normalizedBaseURL("/"), "/")
    XCTAssertEqual(AdminPathEncoding.normalizedBaseURL("///"), "/")
    XCTAssertEqual(AdminPathEncoding.normalizedBaseURL("/admin-console"), "/admin-console")
    XCTAssertEqual(AdminPathEncoding.normalizedBaseURL("/admin-console/"), "/admin-console")
    XCTAssertEqual(AdminPathEncoding.normalizedBaseURL("/ops///"), "/ops")
    XCTAssertEqual(AdminPathEncoding.normalizedBaseURL(" /database/ "), "/database")

    XCTAssertEqual(AdminPathEncoding.join("/", ["articles"]), "/articles")
    XCTAssertEqual(AdminPathEncoding.join("/", ["articles", "42", "edit"]), "/articles/42/edit")
    XCTAssertEqual(AdminPathEncoding.join("///", ["articles", "delete"]), "/articles/delete")
    XCTAssertEqual(AdminPathEncoding.join("/ops/", ["articles", "row%2F1", "edit"]), "/ops/articles/row%2F1/edit")
    XCTAssertEqual(AdminPathEncoding.join("/ops///", ["users", "u1", "suspend"]), "/ops/users/u1/suspend")
    XCTAssertEqual(AdminPathEncoding.join("/admin", ["~.", "edit"]), "/admin/~./edit")
    XCTAssertEqual(AdminPathEncoding.join("/", ["/articles", "/edit"]), "/articles/edit")
    XCTAssertEqual(AdminPathEncoding.join("/", ["", "articles"]), "/articles")
    XCTAssertEqual(AdminPathEncoding.join("/", []), "/")
    XCTAssertEqual(AdminPathEncoding.join("/ops/", []), "/ops")
    XCTAssertEqual(AdminPathEncoding.join("", ["articles"]), "")
    XCTAssertEqual(AdminPathEncoding.join("   ", ["articles"]), "")
  }
}
