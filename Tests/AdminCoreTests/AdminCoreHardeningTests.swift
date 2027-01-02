import DOMBuilder
import Foundation
import HTMLBuilder
import WebTypes
import XCTest

@testable import AdminCore

/// Hardening unit tests covering forms, field renderers, routing, pagination,
/// bulk deletion, and registry contracts across `admin-core`.
final class AdminCoreHardeningTests: XCTestCase {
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

  // MARK: - Disjoint form namespaces prevent column/metadata collisions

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

  // MARK: - CRLF normalization vs exact UTF-8 byte equality

  func testAdminRowEditFormCRLFNormalizationAndExactUTF8Equality() {
    XCTAssertTrue(AdminRowEditForm.crlfNormalizedEqual("a\nb", "a\r\nb"))
    XCTAssertFalse(AdminRowEditForm.utf8Equal("a\nb", "a\r\nb"))
    XCTAssertFalse(AdminRowEditForm.utf8Equal("é", "e\u{0301}"))
    XCTAssertFalse(AdminRowEditForm.crlfNormalizedEqual("é", "e\u{0301}"))
    XCTAssertTrue(AdminRowEditForm.utf8Equal("hello\nworld", "hello\nworld"))
  }

  // MARK: - Schema-driven TableRowCreatorView never hides non-generated `id`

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

  // MARK: - Multiselect and tag controls preserve multiValues, required, readOnly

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

  // MARK: - Slug source binding metadata & slugify helper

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

  // MARK: - Required SelectView carries data-required and aria-required

  func testRequiredSelectMarksDataRequiredAndAriaRequired() throws {
    let field = FieldConfig.select("kind", label: "Kind", options: [("a", "A")], required: true)
    let all = AdminFieldRenderer.render(field, value: "").flatMap { elements(in: $0) }
    let selectView = try XCTUnwrap(all.first { hasClass("select-view", in: $0) })
    XCTAssertEqual(attribute("data-required", in: selectView), "true")
    let handle = try XCTUnwrap(all.first { hasClass("select-handle", in: $0) })
    XCTAssertEqual(attribute("aria-required", in: handle), "true")
  }

  // MARK: - Custom admin base routes and empty-base disabling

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

  // MARK: - Strict bulk-delete JSON verification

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
        requestedIDs: ["a", "b"],
        contentType: "application/json",
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["a"]}"#,
        requestedIDs: ["a"],
        contentType: "text/html",
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["a"]}"#,
        requestedIDs: ["a"],
        contentType: "application/json",
        redirected: true
      )
    )
  }

  // MARK: - Pagination clamping, overflow-safe ordinals, `#` column collision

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

  // MARK: - Registry validation and deterministic secondary sort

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

  // MARK: - Bulk moderation button disabled predicate

  func testUsersBulkActionDisabledStateStaysDisabledWhileInFlight() {
    XCTAssertTrue(UsersBulkActionState.buttonsDisabled(inFlight: true, hasSelection: true, hasValidBaseURL: true))
    XCTAssertTrue(UsersBulkActionState.buttonsDisabled(inFlight: false, hasSelection: false, hasValidBaseURL: true))
    XCTAssertTrue(UsersBulkActionState.buttonsDisabled(inFlight: false, hasSelection: true, hasValidBaseURL: false))
    XCTAssertFalse(UsersBulkActionState.buttonsDisabled(inFlight: false, hasSelection: true, hasValidBaseURL: true))
  }

  // MARK: - Admin checkbox paired hidden input & multi-select snapshot encoding

  func testAdminCheckboxRendersPairedHiddenFalseInputAlignedWithCheckedState() throws {
    let flagField = FieldConfig.checkbox("enabled", label: "Enabled")

    // Checked checkbox -> paired hidden input is disabled so only "true" submits.
    let checkedEls = AdminFieldRenderer.render(
      flagField,
      value: "true",
      nameOverride: AdminRowEditForm.columnKey("enabled")
    ).flatMap { elements(in: $0) }
    let checkedBox = try XCTUnwrap(
      checkedEls.first { $0.tag == "input" && attribute("type", in: $0) == "checkbox" }
    )
    XCTAssertEqual(attribute("name", in: checkedBox), AdminRowEditForm.columnKey("enabled"))
    XCTAssertNotNil(attribute("checked", in: checkedBox))
    let checkedHidden = try XCTUnwrap(
      checkedEls.first {
        $0.tag == "input"
          && attribute("type", in: $0) == "hidden"
          && hasClass("admin-checkbox-unchecked-value", in: $0)
      }
    )
    XCTAssertEqual(attribute("name", in: checkedHidden), AdminRowEditForm.columnKey("enabled"))
    XCTAssertEqual(attribute("value", in: checkedHidden), "false")
    XCTAssertEqual(attribute("data-checkbox-for", in: checkedHidden), "field-enabled")
    XCTAssertNotNil(attribute("disabled", in: checkedHidden))

    // Unchecked checkbox -> paired hidden input is enabled so "false" submits.
    let uncheckedEls = AdminFieldRenderer.render(
      flagField,
      value: "false",
      nameOverride: AdminRowEditForm.columnKey("enabled")
    ).flatMap { elements(in: $0) }
    let uncheckedHidden = try XCTUnwrap(
      uncheckedEls.first {
        $0.tag == "input"
          && attribute("type", in: $0) == "hidden"
          && hasClass("admin-checkbox-unchecked-value", in: $0)
      }
    )
    XCTAssertEqual(attribute("value", in: uncheckedHidden), "false")
    XCTAssertNil(attribute("disabled", in: uncheckedHidden))

    // Read-only checkbox omits paired hidden input.
    let readOnlyFlag = FieldConfig(name: "locked", label: "Locked", fieldType: .checkbox, readOnly: true)
    let readOnlyEls = AdminFieldRenderer.render(readOnlyFlag, value: "false").flatMap { elements(in: $0) }
    XCTAssertTrue(readOnlyEls.filter { hasClass("admin-checkbox-unchecked-value", in: $0) }.isEmpty)
  }

  func testMultiSelectSnapshotEncodingDistinguishesAllSelectedOptionsAndRevertsCleanly() {
    let base = TableRowEditorSnapshot.encodeMultiSelect(
      name: "__gnorium_col[roles]",
      selectedValues: ["editor", "viewer"]
    )
    let changedSecond = TableRowEditorSnapshot.encodeMultiSelect(
      name: "__gnorium_col[roles]",
      selectedValues: ["editor"]
    )
    let reverted = TableRowEditorSnapshot.encodeMultiSelect(
      name: "__gnorium_col[roles]",
      selectedValues: ["editor", "viewer"]
    )
    let empty = TableRowEditorSnapshot.encodeMultiSelect(
      name: "__gnorium_col[roles]",
      selectedValues: []
    )
    let commaSplitA = TableRowEditorSnapshot.encodeMultiSelect(
      name: "__gnorium_col[roles]",
      selectedValues: ["a,b", "c"]
    )
    let commaSplitB = TableRowEditorSnapshot.encodeMultiSelect(
      name: "__gnorium_col[roles]",
      selectedValues: ["a", "b,c"]
    )

    XCTAssertNotEqual(base, changedSecond)
    XCTAssertEqual(base, reverted)
    XCTAssertNotEqual(base, empty)
    XCTAssertNotEqual(commaSplitA, commaSplitB)
  }

  // MARK: - Server-paginated TableBrowserView & UsersView disable client sorting

  func testTableBrowserAndUsersDisableClientSideSortingAndAlignOrdinalNumber() throws {
    let browserRoot = TableBrowserView(
      tableName: "articles",
      columns: ["id", "title"],
      rows: [TableRowData(cells: ["id": "1", "title": "First"])],
      totalCount: 50,
      currentPage: 1,
      totalPages: 2
    ).build()
    let browserEls = elements(in: browserRoot)
    let browserHeaders = browserEls.filter { $0.tag == "th" && hasClass("table-column-header", in: $0) }
    XCTAssertEqual(browserHeaders.count, 3)
    XCTAssertEqual(attribute("data-align", in: browserHeaders[0]), "number")
    for header in browserHeaders {
      XCTAssertNil(attribute("aria-sort", in: header))
      XCTAssertTrue(elements(in: header).filter { $0.tag == "button" }.isEmpty)
    }

    let usersRoot = UsersView(
      users: [UserRow(id: "u1", username: "alice", joinedDate: "Oct 11, 2026")],
      currentPage: 1,
      totalPages: 2
    ).build()
    let usersEls = elements(in: usersRoot)
    let userHeaders = usersEls.filter { $0.tag == "th" && hasClass("table-column-header", in: $0) }
    XCTAssertEqual(userHeaders.count, 5)
    for header in userHeaders {
      XCTAssertNil(attribute("aria-sort", in: header))
      XCTAssertTrue(elements(in: header).filter { $0.tag == "button" }.isEmpty)
    }
  }

  // MARK: - Masked PK details, accessible dialogs/alerts, Navbar routes & form guards

  func testTableRowDetailsMasksPrimaryKeyAndRendersAccessibleDeleteDialogWhenEditable() throws {
    let maskedRoot = TableRowDetailsView(
      tableName: "rate_limits",
      columns: ["bucket", "hits"],
      rowData: ["bucket": "[redacted]", "hits": "3"],
      rowID: "secret-bucket",
      config: TableBrowserConfig(editable: true, primaryKey: "bucket", primaryKeyMasked: true)
    ).build()
    let maskedEls = elements(in: maskedRoot)
    let maskedSubtitle = try XCTUnwrap(maskedEls.first { hasClass("row-detail-subtitle", in: $0) })
    XCTAssertEqual(text(in: maskedSubtitle), "Row —")
    XCTAssertTrue(maskedEls.filter { hasClass("row-detail-actions", in: $0) }.isEmpty)
    XCTAssertTrue(maskedEls.filter { $0.tag == "dialog" }.isEmpty)
    XCTAssertTrue(maskedEls.filter { hasClass("row-detail-error", in: $0) }.isEmpty)

    let editableRoot = TableRowDetailsView(
      tableName: "items",
      columns: ["id", "name"],
      rowData: ["id": "r-42", "name": "Alpha"],
      rowID: "r-42",
      config: TableBrowserConfig(editable: true)
    ).build()
    let editableEls = elements(in: editableRoot)
    let editableSubtitle = try XCTUnwrap(editableEls.first { hasClass("row-detail-subtitle", in: $0) })
    XCTAssertEqual(text(in: editableSubtitle), "Row r-42")
    let dialog = try XCTUnwrap(
      editableEls.first { $0.tag == "dialog" && hasClass("row-detail-delete-dialog", in: $0) }
    )
    XCTAssertTrue(text(in: dialog).contains("Delete row r-42?"))
    let errorWrapper = try XCTUnwrap(editableEls.first { hasClass("row-detail-error", in: $0) })
    XCTAssertNotNil(attribute("hidden", in: errorWrapper))
    let errorAlert = try XCTUnwrap(elements(in: errorWrapper).first { attribute("role", in: $0) == "alert" })
    XCTAssertEqual(attribute("aria-live", in: errorAlert), "assertive")
  }

  func testIndexViewAndUsersViewRenderAccessibleConfirmDialogsAndHiddenAlertBanners() throws {
    let indexRoot = IndexView(
      admin: AnyModelAdmin(SameNameAdminA()),
      rows: [ListRow(id: "item-1", values: ["id": "item-1"])]
    ).build()
    let indexEls = elements(in: indexRoot)
    XCTAssertNotNil(indexEls.first { $0.tag == "dialog" && hasClass("index-delete-dialog", in: $0) })
    let indexError = try XCTUnwrap(indexEls.first { hasClass("index-error", in: $0) })
    XCTAssertNotNil(attribute("hidden", in: indexError))
    XCTAssertNotNil(elements(in: indexError).first { attribute("role", in: $0) == "alert" })
    XCTAssertEqual(IndexDeletePrompt.title(selectedCount: 1), "Delete 1 item?")
    XCTAssertEqual(IndexDeletePrompt.title(selectedCount: 3), "Delete 3 items?")

    let usersRoot = UsersView(
      users: [UserRow(id: "u-1", username: "alice")]
    ).build()
    let usersEls = elements(in: usersRoot)
    XCTAssertNotNil(usersEls.first { $0.tag == "dialog" && hasClass("users-action-dialog", in: $0) })
    let usersError = try XCTUnwrap(usersEls.first { hasClass("users-error", in: $0) })
    XCTAssertNotNil(attribute("hidden", in: usersError))
    XCTAssertNotNil(elements(in: usersError).first { attribute("role", in: $0) == "alert" })
  }

  func testNavbarAndLayoutUseNormalizedConfigurationRoutesAndOmitEmptySignOut() throws {
    Configuration.shared = Configuration(baseRoute: "/ops/")
    let opsNavRoot = AdminCoreNavbarView(username: "alice").build()
    let opsNavRootEl = try XCTUnwrap(opsNavRoot as? DOM.Element)
    XCTAssertTrue(hasClass("admin-core-navbar-view", in: opsNavRootEl))
    let opsNavEls = elements(in: opsNavRoot)
    let opsBrand = try XCTUnwrap(opsNavEls.first { hasClass("admin-core-navbar-brand", in: $0) })
    XCTAssertEqual(opsBrand.tag, "a")
    XCTAssertEqual(attribute("href", in: opsBrand), "/ops")
    let opsSignOutForm = try XCTUnwrap(opsNavEls.first { $0.tag == "form" })
    XCTAssertEqual(attribute("action", in: opsSignOutForm), "/ops/sign-out")

    let opsLayoutEls = elements(
      in: AdminCoreLayoutView(username: "alice", showNavbar: true) { [] }.build()
    )
    let opsLayoutForm = try XCTUnwrap(opsLayoutEls.first { $0.tag == "form" })
    XCTAssertEqual(attribute("action", in: opsLayoutForm), "/ops/sign-out")

    Configuration.shared = Configuration(baseRoute: "   ")
    let emptyNavEls = elements(in: AdminCoreNavbarView(username: "alice").build())
    let emptyBrand = try XCTUnwrap(emptyNavEls.first { hasClass("admin-core-navbar-brand", in: $0) })
    XCTAssertEqual(emptyBrand.tag, "span")
    XCTAssertNil(attribute("href", in: emptyBrand))
    XCTAssertTrue(emptyNavEls.filter { $0.tag == "form" }.isEmpty)

    let emptyLayoutEls = elements(
      in: AdminCoreLayoutView(username: "alice", showNavbar: true) { [] }.build()
    )
    XCTAssertTrue(emptyLayoutEls.filter { $0.tag == "form" }.isEmpty)
  }

  func testTableRowEditorAndCreatorOmitFormsWhenRouteOrIdentityIsMissing() {
    let editorNoBase = elements(
      in: TableRowEditorView(
        tableName: "items",
        columns: ["id", "name"],
        rowData: ["id": "1", "name": "A"],
        rowID: "1",
        config: TableBrowserConfig(baseURL: "")
      ).build()
    )
    XCTAssertTrue(editorNoBase.filter { $0.tag == "form" }.isEmpty)
    XCTAssertTrue(editorNoBase.filter { $0.tag == "button" && attribute("type", in: $0) == "submit" }.isEmpty)

    let editorNoRowID = elements(
      in: TableRowEditorView(
        tableName: "items",
        columns: ["id", "name"],
        rowData: ["name": "A"],
        rowID: ""
      ).build()
    )
    XCTAssertTrue(editorNoRowID.filter { $0.tag == "form" }.isEmpty)

    let editorMaskedPK = elements(
      in: TableRowEditorView(
        tableName: "items",
        columns: ["id", "name"],
        rowData: ["id": "[redacted]", "name": "A"],
        rowID: "1",
        config: TableBrowserConfig(primaryKeyMasked: true)
      ).build()
    )
    XCTAssertTrue(editorMaskedPK.filter { $0.tag == "form" }.isEmpty)

    let creatorNoBase = elements(
      in: TableRowCreatorView(
        tableName: "items",
        data: FormData(),
        columns: ["name"],
        config: TableBrowserConfig(baseURL: "")
      ).build()
    )
    XCTAssertTrue(creatorNoBase.filter { $0.tag == "form" }.isEmpty)
    XCTAssertTrue(creatorNoBase.filter { $0.tag == "button" && attribute("type", in: $0) == "submit" }.isEmpty)

    let creatorNoTable = elements(
      in: TableRowCreatorView(
        tableName: "",
        data: FormData(),
        columns: ["name"]
      ).build()
    )
    XCTAssertTrue(creatorNoTable.filter { $0.tag == "form" }.isEmpty)
  }

  // MARK: - Root mount ("/") and trailing-slash base URL normalization

  private struct SelectFieldAdmin: ModelAdmin {
    let modelName = "Article"
    let modelNamePlural = "Articles"
    let urlPath = "articles"
    let listFields = ["id", "status"]
    var editFields: [FieldConfig] {
      [
        FieldConfig(name: "id", label: "ID", fieldType: .text, readOnly: true),
        .select("status", label: "Status", options: [("draft", "Draft"), ("live", "Live")], required: true),
      ]
    }
  }

  private func assertNoProtocolRelativeURLs(
    in root: DOM.Node,
    context: String,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    for el in elements(in: root) {
      for attr in ["action", "href", "data-url", "data-base-url", "data-base-route"] {
        if let value = attribute(attr, in: el) {
          XCTAssertFalse(
            value.hasPrefix("//"),
            "\(context) emitted protocol-relative \(attr)=\(value)",
            file: file,
            line: line
          )
          XCTAssertFalse(
            value.contains("//"),
            "\(context) emitted duplicate slash in \(attr)=\(value)",
            file: file,
            line: line
          )
        }
      }
    }
  }

  func testAllAdminViewsAvoidProtocolRelativeURLsOnRootAndTrailingSlashBases() throws {
    for mount in ["/", "/ops/"] {
      let prefix = mount == "/" ? "" : "/ops"
      Configuration.shared = Configuration(baseRoute: mount)

      let signInRoot = SignInView().build()
      assertNoProtocolRelativeURLs(in: signInRoot, context: "SignInView(\(mount))")
      let signInForm = try XCTUnwrap(elements(in: signInRoot).first { $0.tag == "form" })
      XCTAssertEqual(attribute("action", in: signInForm), "\(prefix)/sign-in")

      let registerRoot = RegisterView(token: "invite-1").build()
      assertNoProtocolRelativeURLs(in: registerRoot, context: "RegisterView(\(mount))")
      let registerForm = try XCTUnwrap(elements(in: registerRoot).first { $0.tag == "form" })
      XCTAssertEqual(attribute("action", in: registerForm), "\(prefix)/register/invite-1")

      let indexRoot = IndexView(
        admin: AnyModelAdmin(SelectFieldAdmin()),
        rows: [ListRow(id: "42", values: ["id": "42", "status": "draft"])]
      ).build()
      assertNoProtocolRelativeURLs(in: indexRoot, context: "IndexView(\(mount))")
      let addLink = try XCTUnwrap(elements(in: indexRoot).first { $0.tag == "a" && attribute("href", in: $0)?.hasSuffix("/new") == true })
      XCTAssertEqual(attribute("href", in: addLink), "\(prefix)/articles/new")
      let indexActions = try XCTUnwrap(elements(in: indexRoot).first { hasClass("index-actions", in: $0) })
      XCTAssertEqual(attribute("data-base-route", in: indexActions), mount == "/" ? "/" : "/ops")
    }

    // Explicit "/" and trailing-slash baseURLs on DatabaseView, TableBrowserView,
    // TableRowCreatorView, TableRowDetailsView, TableRowEditorView, and UsersView.
    for explicitBase in ["/", "/database/"] {
      let prefix = explicitBase == "/" ? "" : "/database"

      let dbConfig = DatabaseViewConfig(baseURL: explicitBase)
      XCTAssertEqual(dbConfig.baseURL, explicitBase == "/" ? "/" : "/database")
      let dbRoot = DatabaseView(
        tables: [TableDisplayInfo(name: "articles", rowCount: 3)],
        config: dbConfig
      ).build()
      assertNoProtocolRelativeURLs(in: dbRoot, context: "DatabaseView(\(explicitBase))")
      let dbLink = try XCTUnwrap(elements(in: dbRoot).first { $0.tag == "a" })
      XCTAssertEqual(attribute("href", in: dbLink), "\(prefix)/articles")

      let browserConfig = TableBrowserConfig(baseURL: explicitBase, backURL: explicitBase, editable: true)
      XCTAssertEqual(browserConfig.baseURL, explicitBase == "/" ? "/" : "/database")
      XCTAssertEqual(browserConfig.backURL, explicitBase == "/" ? "/" : "/database")

      let browserRoot = TableBrowserView(
        tableName: "articles",
        columns: ["id", "title"],
        rows: [TableRowData(cells: ["id": "42", "title": "Hello"])],
        totalCount: 50,
        currentPage: 2,
        totalPages: 3,
        config: browserConfig
      ).build()
      assertNoProtocolRelativeURLs(in: browserRoot, context: "TableBrowserView(\(explicitBase))")
      let browserEls = elements(in: browserRoot)
      let rowLink = try XCTUnwrap(browserEls.first { $0.tag == "a" && attribute("href", in: $0) == "\(prefix)/articles/42" })
      XCTAssertEqual(attribute("href", in: rowLink), "\(prefix)/articles/42")
      let deleteForm = try XCTUnwrap(browserEls.first { $0.tag == "form" && hasClass("table-browser-delete-form", in: $0) })
      XCTAssertEqual(attribute("action", in: deleteForm), "\(prefix)/articles/delete")
      let paginationLinks = browserEls.filter { $0.tag == "a" }.compactMap { attribute("href", in: $0) }
      XCTAssertTrue(paginationLinks.contains("\(prefix)/articles?page=1"))
      XCTAssertTrue(paginationLinks.contains("\(prefix)/articles?page=3"))

      let creatorRoot = TableRowCreatorView(
        tableName: "articles",
        data: FormData(),
        columns: ["title"],
        config: browserConfig
      ).build()
      assertNoProtocolRelativeURLs(in: creatorRoot, context: "TableRowCreatorView(\(explicitBase))")
      let creatorForm = try XCTUnwrap(elements(in: creatorRoot).first { $0.tag == "form" })
      XCTAssertEqual(attribute("action", in: creatorForm), "\(prefix)/articles")

      let detailsRoot = TableRowDetailsView(
        tableName: "articles",
        columns: ["id", "title"],
        rowData: ["id": "42", "title": "Hello"],
        rowID: "42",
        config: browserConfig
      ).build()
      assertNoProtocolRelativeURLs(in: detailsRoot, context: "TableRowDetailsView(\(explicitBase))")
      let editLink = try XCTUnwrap(elements(in: detailsRoot).first { $0.tag == "a" })
      XCTAssertEqual(attribute("href", in: editLink), "\(prefix)/articles/42/edit")

      let editorRoot = TableRowEditorView(
        tableName: "articles",
        columns: ["id", "title"],
        rowData: ["id": "42", "title": "Hello"],
        rowID: "42",
        config: browserConfig
      ).build()
      assertNoProtocolRelativeURLs(in: editorRoot, context: "TableRowEditorView(\(explicitBase))")
      let editorForm = try XCTUnwrap(elements(in: editorRoot).first { $0.tag == "form" })
      XCTAssertEqual(attribute("action", in: editorForm), "\(prefix)/articles/42")
    }

    for usersBase in ["/", "/users/"] {
      let prefix = usersBase == "/" ? "" : "/users"
      let usersConfig = UsersViewConfig(baseURL: usersBase)
      XCTAssertEqual(usersConfig.baseURL, usersBase == "/" ? "/" : "/users")
      let usersRoot = UsersView(
        users: [UserRow(id: "u-1", username: "alice")],
        config: usersConfig,
        currentPage: 2,
        totalPages: 3
      ).build()
      assertNoProtocolRelativeURLs(in: usersRoot, context: "UsersView(\(usersBase))")
      let usersEls = elements(in: usersRoot)
      let userLinks = usersEls.filter { $0.tag == "a" }.compactMap { attribute("href", in: $0) }
      XCTAssertTrue(userLinks.contains("\(prefix)/u-1"))
      let expectedPageBase = usersBase == "/" ? "/" : "/users"
      XCTAssertTrue(userLinks.contains("\(expectedPageBase)?page=1"))
      XCTAssertTrue(userLinks.contains("\(expectedPageBase)?page=3"))
    }
  }

  // MARK: - CRLF multiline values in TableRowEditorView.usesTextArea

  func testTableRowEditorUsesTextAreaForCRLFAndRendersTextAreaForMultilineRows() throws {
    XCTAssertTrue(TableRowEditorView.usesTextArea(column: "note", value: "line1\r\nline2"))
    XCTAssertTrue(TableRowEditorView.usesTextArea(column: "note", value: "line1\nline2"))
    XCTAssertTrue(TableRowEditorView.usesTextArea(column: "note", value: "line1\rline2"))
    XCTAssertTrue(TableRowEditorView.usesTextArea(column: "note", value: "line1\n\u{0301}line2"))
    XCTAssertFalse(TableRowEditorView.usesTextArea(column: "note", value: "single line"))

    let editorRoot = TableRowEditorView(
      tableName: "notes",
      columns: ["id", "body"],
      rowData: ["id": "1", "body": "first line\r\nsecond line"],
      rowID: "1"
    ).build()
    let all = elements(in: editorRoot)
    let bodyKey = AdminRowEditForm.columnKey("body")
    let textarea = try XCTUnwrap(all.first { $0.tag == "textarea" && attribute("name", in: $0) == bodyKey })
    XCTAssertEqual(text(in: textarea), "first line\r\nsecond line")
    XCTAssertNil(all.first { $0.tag == "input" && attribute("name", in: $0) == bodyKey })
  }

  // MARK: - TableRowEditorView select-change dirty tracking structure and client binding

  func testTableRowEditorRendersSelectViewTrackingStructureAndBindsSelectChangeDirectly() throws {
    let editorRoot = TableRowEditorView(
      tableName: "articles",
      data: FormData(id: "42", values: ["id": "42", "status": "draft"]),
      admin: AnyModelAdmin(SelectFieldAdmin())
    ).build()
    let all = elements(in: editorRoot)
    let form = try XCTUnwrap(all.first { $0.tag == "form" && hasClass("table-editor-form", in: $0) })
    let formEls = elements(in: form)

    XCTAssertNotNil(
      formEls.first { $0.tag == "input" && hasClass("table-editor-changed-fields", in: $0) }
    )
    let statusBlock = try XCTUnwrap(
      formEls.first { hasClass("table-editor-field-block", in: $0) && attribute("data-column-seg", in: $0) == "status" }
    )
    let selectView = try XCTUnwrap(elements(in: statusBlock).first { hasClass("select-view", in: $0) })
    let hiddenInput = try XCTUnwrap(
      elements(in: selectView).first { $0.tag == "input" && hasClass("select-hidden-input", in: $0) }
    )
    XCTAssertEqual(attribute("name", in: hiddenInput), AdminRowEditForm.columnKey("status"))
    XCTAssertEqual(attribute("value", in: hiddenInput), "draft")

    // Verify client hydration binds "select-change" directly on each `.select-view` inside the form.
    let editorSourceURL = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()  // AdminCoreTests
      .deletingLastPathComponent()  // Tests
      .deletingLastPathComponent()  // admin-core
      .appendingPathComponent("Sources/AdminCore/Views/Pages/TableRowEditorView.swift")
    let editorSource = try String(contentsOf: editorSourceURL, encoding: .utf8)
    XCTAssertTrue(editorSource.contains(#"form.querySelectorAll(".select-view")"#))
    XCTAssertTrue(editorSource.contains(#"selectView.addEventListener("select-change")"#))
  }

  // MARK: - RecoveryCodesView siteName parameterization

  func testRecoveryCodesViewUsesConfiguredOrExplicitSiteNameWithoutHardcodedBrand() throws {
    Configuration.shared = Configuration(baseRoute: "/admin-console", siteName: "")
    let unbrandedHTML = RecoveryCodesView(
      username: "alice",
      codes: ["ABCD-EFGH"],
      continueURL: "/account"
    ).build().render()
    XCTAssertTrue(unbrandedHTML.contains(#"download="recovery-codes-alice.txt""#))
    XCTAssertFalse(unbrandedHTML.lowercased().contains("gnorium"))

    Configuration.shared = Configuration(baseRoute: "/admin-console", siteName: "Acme Ops")
    let configuredHTML = RecoveryCodesView(
      username: "alice",
      codes: ["ABCD-EFGH"],
      continueURL: "/account"
    ).build().render()
    XCTAssertTrue(configuredHTML.contains(#"download="acme-ops-recovery-codes-alice.txt""#))
    XCTAssertTrue(configuredHTML.contains("Acme%20Ops%20recovery%20codes%20for%20%40alice"))

    let explicitHTML = RecoveryCodesView(
      username: "admin",
      codes: ["ABCD-EFGH"],
      continueURL: "/admin-console",
      siteName: "Gnorium"
    ).build().render()
    XCTAssertTrue(explicitHTML.contains(#"download="gnorium-recovery-codes-admin.txt""#))
    XCTAssertTrue(explicitHTML.contains("Gnorium%20recovery%20codes%20for%20%40admin"))
  }
}
