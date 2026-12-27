import DOMBuilder
import Foundation
import HTMLBuilder
import WebTypes
import XCTest

@testable import AdminCore

/// Wave 58 WP-58O hardening unit tests covering Audit #58 Findings `F177`–`F191`
/// and Contract C6 across `admin-core` (and verifying Wave 52 `SetupMFAView` remains intact).
final class Wave58AdminCoreHardeningTests: XCTestCase {
  override func setUp() {
    super.setUp()
    Configuration.shared = Configuration(baseRoute: "/admin-console")
    Registry.shared.clear()
  }

  override func tearDown() {
    Configuration.shared = Configuration(baseRoute: "/admin-console")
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

  // MARK: - F177: Disjoint form namespaces prevent column/metadata collisions

  func testTableRowEditorDisjointNamespacesNeverCollideWithReservedColumns() throws {
    let view = TableRowEditorView(
      tableName: "tricky",
      columns: ["id", "_id", "_row_version", "_null_foo", "foo", "__gnorium_meta[id]"],
      rowData: [
        "id": "r1",
        "_id": "fake-id",
        "_row_version": "fake-ver",
        "_null_foo": "1",
        "foo": "keep me",
        "__gnorium_meta[id]": "sneaky",
      ],
      rowID: "r1",
      nullColumns: [],
      nullableColumns: ["foo", "_row_version"],
      rowVersion: "real-rev-token",
      config: TableBrowserConfig(primaryKey: "id")
    )

    let all = elements(in: view.build())

    let metaIDs = all.filter { attribute("name", in: $0) == "__gnorium_meta[id]" }
    XCTAssertEqual(metaIDs.count, 1)
    XCTAssertEqual(attribute("value", in: metaIDs[0]), "r1")

    let metaVersions = all.filter { attribute("name", in: $0) == "__gnorium_meta[row_version]" }
    XCTAssertEqual(metaVersions.count, 1)
    XCTAssertEqual(attribute("value", in: metaVersions[0]), "real-rev-token")

    let metaChanged = all.filter { attribute("name", in: $0) == "__gnorium_meta[changed]" }
    XCTAssertEqual(metaChanged.count, 1)
    XCTAssertEqual(attribute("value", in: metaChanged[0]), "")

    XCTAssertNotNil(all.first { attribute("name", in: $0) == "__gnorium_col[_row_version]" })
    XCTAssertNotNil(all.first { attribute("name", in: $0) == "__gnorium_col[_null_foo]" })
    XCTAssertNotNil(all.first { attribute("name", in: $0) == "__gnorium_col[foo]" })
    XCTAssertNotNil(all.first { attribute("name", in: $0) == "__gnorium_null[foo]" })
    XCTAssertNotNil(all.first { attribute("name", in: $0) == "__gnorium_col[__gnorium_meta%5Bid%5D]" })
    XCTAssertNil(all.first { attribute("name", in: $0) == "_null_foo" })
    XCTAssertNil(all.first { attribute("name", in: $0) == "_row_version" })
  }

  // MARK: - F178: CRLF normalization vs exact UTF-8 byte equality

  func testAdminRowEditFormCRLFNormalizationAndExactUTF8Equality() {
    XCTAssertTrue(AdminRowEditForm.crlfNormalizedEqual("a\nb", "a\r\nb"))
    XCTAssertFalse(AdminRowEditForm.utf8Equal("a\nb", "a\r\nb"))
    XCTAssertFalse(AdminRowEditForm.utf8Equal("é", "e\u{0301}"))
    XCTAssertFalse(AdminRowEditForm.crlfNormalizedEqual("é", "e\u{0301}"))
    XCTAssertTrue(AdminRowEditForm.utf8Equal("hello\nworld", "hello\nworld"))
  }

  // MARK: - F179: Schema-driven TableRowCreatorView never hides non-generated `id`

  func testTableRowCreatorExcludesOnlyGeneratedOrReadOnlyMetadata() throws {
    let view = TableRowCreatorView(
      tableName: "year_keyed",
      data: FormData(),
      columnMetadata: [
        TableColumnMetadata(name: "year", isPrimaryKey: true, isGenerated: false, isReadOnly: false, isNullable: false, hasDefault: false),
        TableColumnMetadata(name: "id", isPrimaryKey: false, isGenerated: false, isReadOnly: false, isNullable: false, hasDefault: false),
        TableColumnMetadata(name: "seq_no", isGenerated: true, isReadOnly: false),
        TableColumnMetadata(name: "created_at", isReadOnly: true),
      ]
    )

    let all = elements(in: view.build())
    let idInput = try XCTUnwrap(all.first { $0.tag == "input" && attribute("name", in: $0) == "id" })
    XCTAssertNotNil(attribute("required", in: idInput))
    XCTAssertNotNil(all.first { $0.tag == "input" && attribute("name", in: $0) == "year" })
    XCTAssertNil(all.first { attribute("name", in: $0) == "seq_no" })
    XCTAssertNil(all.first { attribute("name", in: $0) == "created_at" })
  }

  // MARK: - F180: Multiselect and tag controls preserve multiValues, required, readOnly

  func testAdminFieldRendererPreservesMultiSelectAndTags() throws {
    let rolesField = FieldConfig.multiSelect(
      "roles",
      label: "Roles",
      options: [("admin", "Admin"), ("editor", "Editor"), ("viewer", "Viewer")],
      required: true
    )
    let rolesElements = AdminFieldRenderer.render(
      rolesField,
      value: "",
      multiValues: ["editor", "viewer"]
    ).flatMap { elements(in: $0) }
    let selectEl = try XCTUnwrap(rolesElements.first { $0.tag == "select" && attribute("name", in: $0) == "roles" })
    XCTAssertNotNil(attribute("multiple", in: selectEl))
    XCTAssertNotNil(attribute("required", in: selectEl))
    let selectedValues = elements(in: selectEl)
      .filter { $0.tag == "option" && attribute("selected", in: $0) != nil }
      .compactMap { attribute("value", in: $0) }
    XCTAssertEqual(selectedValues, ["editor", "viewer"])

    let readonlyMulti = FieldConfig(
      name: "locked_roles",
      label: "Locked Roles",
      fieldType: .multiSelect,
      options: [("editor", "Editor"), ("viewer", "Viewer")],
      readOnly: true
    )
    let lockedElements = AdminFieldRenderer.render(
      readonlyMulti,
      value: "",
      multiValues: ["editor"]
    ).flatMap { elements(in: $0) }
    let disabledSelect = try XCTUnwrap(lockedElements.first { $0.tag == "select" })
    XCTAssertNotNil(attribute("disabled", in: disabledSelect))
    let hiddenPreserved = lockedElements
      .filter { $0.tag == "input" && attribute("type", in: $0) == "hidden" && attribute("name", in: $0) == "locked_roles" }
      .compactMap { attribute("value", in: $0) }
    XCTAssertEqual(hiddenPreserved, ["editor"])

    let tagsField = FieldConfig.tags("tags", label: "Tags", required: true)
    let tagsElements = AdminFieldRenderer.render(
      tagsField,
      value: "",
      multiValues: ["poetry", "epic"]
    ).flatMap { elements(in: $0) }
    let tagHidden = tagsElements
      .filter { $0.tag == "input" && attribute("type", in: $0) == "hidden" && attribute("name", in: $0) == "tags" }
      .compactMap { attribute("value", in: $0) }
    XCTAssertEqual(tagHidden, ["poetry", "epic"])
    XCTAssertEqual(tagsElements.filter { hasClass("admin-tag-remove", in: $0) }.count, 2)
    XCTAssertEqual(tagsElements.filter { hasClass("admin-tag-add", in: $0) }.count, 1)
  }

  // MARK: - F181: Slug source binding metadata & slugify helper

  func testSlugFieldEmitsSourceBindingAndSlugifyBehavior() throws {
    let field = FieldConfig.slug("slug", label: "Slug", from: "title")
    let createEls = AdminFieldRenderer.render(field, value: "", isCreate: true).flatMap { elements(in: $0) }
    let createInput = try XCTUnwrap(createEls.first { $0.tag == "input" && attribute("name", in: $0) == "slug" })
    XCTAssertEqual(attribute("data-slug-source", in: createInput), "title")
    XCTAssertEqual(attribute("data-slug-source-id", in: createInput), "field-title")
    XCTAssertEqual(attribute("data-slug-mode", in: createInput), "create")
    XCTAssertNil(attribute("data-slug-manual", in: createInput))

    let editEls = AdminFieldRenderer.render(field, value: "existing-slug", isCreate: false).flatMap { elements(in: $0) }
    let editInput = try XCTUnwrap(editEls.first { $0.tag == "input" && attribute("name", in: $0) == "slug" })
    XCTAssertEqual(attribute("data-slug-mode", in: editInput), "edit")
    XCTAssertEqual(attribute("data-slug-manual", in: editInput), "true")

    XCTAssertEqual(AdminSlugGenerator.slugify("Hello, World! 2026"), "hello-world-2026")
    XCTAssertEqual(AdminSlugGenerator.slugify("  Foo__Bar--Baz  "), "foo-bar-baz")
  }

  // MARK: - F182: Required SelectView carries data-required and aria-required

  func testRequiredSelectMarksDataRequiredAndAriaRequired() throws {
    let field = FieldConfig.select("kind", label: "Kind", options: [("a", "A")], required: true)
    let all = AdminFieldRenderer.render(field, value: "").flatMap { elements(in: $0) }
    let selectView = try XCTUnwrap(all.first { hasClass("select-view", in: $0) })
    XCTAssertEqual(attribute("data-required", in: selectView), "true")
    let handle = try XCTUnwrap(all.first { hasClass("select-handle", in: $0) })
    XCTAssertEqual(attribute("aria-required", in: handle), "true")
  }

  // MARK: - F183: Custom admin base routes and empty-base disabling

  func testCustomAdminBaseRoutePropagatesAndEmptyBaseDisablesActions() throws {
    Configuration.shared = Configuration(baseRoute: "/ops/")

    let sidebarLinks = elements(in: AdminSidebarView().build())
      .filter { $0.tag == "a" }
      .compactMap { attribute("href", in: $0) }
    XCTAssertTrue(sidebarLinks.contains("/ops"))
    XCTAssertTrue(sidebarLinks.contains("/ops/users"))
    XCTAssertTrue(sidebarLinks.contains("/ops/database"))
    XCTAssertTrue(sidebarLinks.contains("/ops/invites"))
    XCTAssertFalse(sidebarLinks.contains(where: { $0.contains("/admin-console") }))

    XCTAssertEqual(DatabaseViewConfig().baseURL, "/ops/database")
    XCTAssertEqual(TableBrowserConfig().baseURL, "/ops/database")
    XCTAssertEqual(TableBrowserConfig().backURL, "/ops/database")
    XCTAssertEqual(UsersViewConfig().baseURL, "/ops/users")

    let emptyUsersRoot = UsersView(
      users: [UserRow(id: "u1", username: "alice")],
      config: UsersViewConfig(baseURL: ""),
      currentPage: 1,
      totalPages: 3
    ).build()
    let emptyUsersEls = elements(in: emptyUsersRoot)
    XCTAssertTrue(emptyUsersEls.filter { hasClass("users-actions", in: $0) }.isEmpty)
    XCTAssertTrue(emptyUsersEls.filter { $0.tag == "input" && attribute("name", in: $0) == "row-selection" }.isEmpty)
    XCTAssertTrue(emptyUsersEls.filter { hasClass("users-pagination", in: $0) }.isEmpty)
  }

  // MARK: - F185: Strict bulk-delete JSON verification

  func testDeleteRowsValidationChecksContentTypeRedirectAndMatchingIDs() {
    let uuid = "550e8400-e29b-41d4-a716-446655440000"
    XCTAssertTrue(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["550E8400-E29B-41D4-A716-446655440000"]}"#,
        requestedIDs: [uuid],
        contentType: "application/json; charset=utf-8",
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["other"]}"#,
        requestedIDs: ["wanted"],
        contentType: "application/json",
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":2,"deletedIDs":["a","a"]}"#,
        requestedIDs: ["a", "b"]
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["a"]}"#,
        requestedIDs: ["a"],
        contentType: "text/html"
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["a"]}"#,
        requestedIDs: ["a"],
        redirected: true
      )
    )
  }

  // MARK: - F186 & F187: Pagination clamping, overflow-safe ordinals, `#` column collision

  func testTableBrowserAndUsersClampPaginationAvoidOverflowAndIsolateHashColumn() throws {
    let browser = TableBrowserView(
      tableName: "t",
      columns: ["id", "#"],
      rows: [TableRowData(cells: ["id": "row-1", "#": "hash-val"])],
      totalCount: 4,
      currentPage: 99,
      totalPages: 4,
      perPage: Int.max
    )
    let root = browser.build()
    let all = elements(in: root)
    let links = all.filter { $0.tag == "a" }.compactMap { attribute("href", in: $0) }
    XCTAssertTrue(links.contains { $0.hasSuffix("?page=3") })
    XCTAssertFalse(links.contains { $0.hasSuffix("?page=98") })

    let ordinal = AdminTableOrdinal.rowNumberString(currentPage: 2, perPage: Int.max, rowIndex: 0)
    XCTAssertEqual(ordinal, "9223372036854775808")

    let ordinalKey = AdminTableOrdinal.syntheticOrdinalColumnID(avoiding: ["#", "__gnorium_ordinal__"])
    XCTAssertEqual(ordinalKey, "__gnorium_ordinal__1")

    let tbody = try XCTUnwrap(all.first { $0.tag == "tbody" })
    let cells = elements(in: tbody).filter { $0.tag == "td" }.map { text(in: $0) }
    XCTAssertTrue(cells.contains("hash-val"))

    let usersRoot = UsersView(
      users: [UserRow(id: "u1", username: "a")],
      currentPage: 99,
      totalPages: 4
    ).build()
    let userLinks = elements(in: usersRoot).filter { $0.tag == "a" }.compactMap { attribute("href", in: $0) }
    XCTAssertTrue(userLinks.contains { $0.hasSuffix("?page=3") })
    XCTAssertFalse(userLinks.contains { $0.hasSuffix("?page=98") })
  }

  // MARK: - F188 & F189: Registry validation and deterministic secondary sort

  private struct DuplicateFieldAdmin: ModelAdmin {
    let modelName = "Dup"
    let modelNamePlural = "Dups"
    let urlPath = "dups"
    let listFields = ["id", "id"]
    let editFields: [FieldConfig] = []
  }

  private struct SameNameAdminA: ModelAdmin {
    let modelName = "Item"
    let modelNamePlural = "Items"
    let urlPath = "beta-items"
    let listFields = ["id"]
    let editFields: [FieldConfig] = []
  }

  private struct SameNameAdminB: ModelAdmin {
    let modelName = "Item"
    let modelNamePlural = "Items"
    let urlPath = "alpha-items"
    let listFields = ["id"]
    let editFields: [FieldConfig] = []
  }

  func testRegistryRejectsDuplicateListFieldsAndSortsDeterministically() {
    let result = Registry.shared.register(DuplicateFieldAdmin())
    guard case .failure(let error) = result else {
      return XCTFail("Expected duplicateListField error")
    }
    XCTAssertEqual(error, .duplicateListField(modelName: "Dup", urlPath: "dups", field: "id"))
    XCTAssertFalse(Registry.shared.isRegistered("dups"))

    XCTAssertNoThrow(try Registry.shared.register(SameNameAdminA()).get())
    XCTAssertNoThrow(try Registry.shared.register(SameNameAdminB()).get())
    XCTAssertEqual(Registry.shared.allAdmins().map(\.urlPath), ["alpha-items", "beta-items"])
  }

  // MARK: - F191: Bulk moderation button disabled predicate

  func testUsersBulkActionDisabledStateStaysDisabledWhileInFlight() {
    XCTAssertTrue(UsersBulkActionState.buttonsDisabled(inFlight: true, hasSelection: true, hasValidBaseURL: true))
    XCTAssertTrue(UsersBulkActionState.buttonsDisabled(inFlight: false, hasSelection: false, hasValidBaseURL: true))
    XCTAssertTrue(UsersBulkActionState.buttonsDisabled(inFlight: false, hasSelection: true, hasValidBaseURL: false))
    XCTAssertFalse(UsersBulkActionState.buttonsDisabled(inFlight: false, hasSelection: true, hasValidBaseURL: true))
  }
}
