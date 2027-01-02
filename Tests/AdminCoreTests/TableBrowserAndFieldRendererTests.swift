import DOMBuilder
import HTMLBuilder
import WebTypes
import XCTest

@testable import AdminCore

final class TableBrowserAndFieldRendererTests: XCTestCase {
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

  // MARK: - Missing or empty primary keys never substitute row indices

  func testTableBrowserOmitsSelectionAndLinksForMissingOrEmptyPrimaryKeys() throws {
    let view = TableBrowserView(
      tableName: "items",
      columns: ["id", "name"],
      rows: [
        TableRowData(cells: ["id": "row-alpha", "name": "Alpha"]),
        TableRowData(cells: ["name": "Missing"]),
        TableRowData(cells: ["id": "", "name": "Empty"]),
        TableRowData(cells: ["id": "   ", "name": "Whitespace"]),
      ],
      totalCount: 4
    )

    let root = view.build()
    let tbody = try XCTUnwrap(elements(in: root).first { $0.tag == "tbody" })
    let rows = tbody.children.compactMap { $0 as? DOM.Element }.filter { $0.tag == "tr" }
    XCTAssertEqual(rows.count, 4)

    // Actionable row 0 keeps its real PK, selection checkbox, and detail link.
    let validRow = rows[0]
    XCTAssertEqual(attribute("data-row-id", in: validRow), "row-alpha")
    XCTAssertEqual(attribute("data-url", in: validRow), "/admin-console/database/items/row-alpha")
    XCTAssertTrue(hasClass("table-row-link", in: validRow))
    let validInputs = elements(in: validRow).filter {
      $0.tag == "input" && attribute("name", in: $0) == "row-selection"
    }
    XCTAssertEqual(validInputs.count, 1)
    XCTAssertEqual(attribute("value", in: validInputs[0]), "row-alpha")
    let validLinks = elements(in: validRow).filter { $0.tag == "a" }
    XCTAssertEqual(validLinks.count, 1)
    XCTAssertEqual(attribute("href", in: validLinks[0]), "/admin-console/database/items/row-alpha")

    // Rows with missing, empty, or whitespace-only PKs are non-actionable and
    // never receive fallback index IDs ("0", "1", "2", "3").
    for keylessRow in rows.dropFirst() {
      XCTAssertNil(attribute("data-row-id", in: keylessRow))
      XCTAssertEqual(attribute("data-row-actionable", in: keylessRow), "false")
      XCTAssertEqual(attribute("data-url", in: keylessRow) ?? "", "")
      XCTAssertFalse(hasClass("table-row-link", in: keylessRow))
      let selectionInputs = elements(in: keylessRow).filter {
        $0.tag == "input" && attribute("name", in: $0) == "row-selection"
      }
      XCTAssertTrue(selectionInputs.isEmpty)
      let links = elements(in: keylessRow).filter { $0.tag == "a" }
      XCTAssertTrue(links.isEmpty)
    }

    let allSelectionValues = elements(in: root)
      .filter { $0.tag == "input" && attribute("name", in: $0) == "row-selection" }
      .compactMap { attribute("value", in: $0) }
    XCTAssertEqual(allSelectionValues, ["row-alpha"])
  }

  func testTableBrowserDisablesSelectionAndBulkActionsWhenNoRowHasPrimaryKey() {
    let view = TableBrowserView(
      tableName: "keyless_view",
      columns: ["name"],
      rows: [
        TableRowData(cells: ["name": "First"]),
        TableRowData(cells: ["name": "Second"]),
      ],
      totalCount: 2,
      config: TableBrowserConfig(editable: true, primaryKey: "id")
    )

    let all = elements(in: view.build())
    XCTAssertTrue(all.filter { $0.tag == "input" && attribute("name", in: $0) == "row-selection" }.isEmpty)
    XCTAssertTrue(all.filter { $0.tag == "input" && attribute("name", in: $0) == "select-all" }.isEmpty)
    XCTAssertTrue(all.filter { hasClass("table-action-toolbar", in: $0) }.isEmpty)
    XCTAssertTrue(all.filter { hasClass("table-browser-delete-form", in: $0) }.isEmpty)
    XCTAssertTrue(all.filter { $0.tag == "tr" && attribute("data-row-id", in: $0) != nil }.isEmpty)
    XCTAssertTrue(all.filter { $0.tag == "a" }.isEmpty)
  }

  func testTableBrowserUsesConfiguredCustomPrimaryKeyOnly() throws {
    let view = TableBrowserView(
      tableName: "codes",
      columns: ["code", "id", "label"],
      rows: [
        TableRowData(cells: ["code": "A/B 1", "id": "ignored", "label": "Valid"]),
        TableRowData(cells: ["id": "99", "label": "Missing configured PK"]),
      ],
      totalCount: 2,
      config: TableBrowserConfig(editable: true, primaryKey: "code")
    )

    let tbody = try XCTUnwrap(elements(in: view.build()).first { $0.tag == "tbody" })
    let rows = tbody.children.compactMap { $0 as? DOM.Element }.filter { $0.tag == "tr" }
    XCTAssertEqual(rows.count, 2)

    XCTAssertEqual(attribute("data-row-id", in: rows[0]), "A/B 1")
    XCTAssertEqual(attribute("data-url", in: rows[0]), "/admin-console/database/codes/A%2FB%201")
    let firstLink = try XCTUnwrap(elements(in: rows[0]).first { $0.tag == "a" })
    XCTAssertEqual(attribute("href", in: firstLink), "/admin-console/database/codes/A%2FB%201")

    XCTAssertNil(attribute("data-row-id", in: rows[1]))
    XCTAssertEqual(attribute("data-row-actionable", in: rows[1]), "false")
    XCTAssertTrue(elements(in: rows[1]).filter { $0.tag == "input" && attribute("name", in: $0) == "row-selection" }.isEmpty)
    XCTAssertTrue(elements(in: rows[1]).filter { $0.tag == "a" }.isEmpty)
  }

  // MARK: - Keyboard-accessible row-detail links in TableBrowserView & UsersView

  func testTableBrowserRendersKeyboardAccessibleEncodedDetailLinksEvenWhenReadOnly() throws {
    let view = TableBrowserView(
      tableName: "user/events",
      columns: ["id", "event"],
      rows: [
        TableRowData(cells: ["id": "row/1 a?x", "event": "login"])
      ],
      totalCount: 1,
      config: TableBrowserConfig(baseURL: "/admin-console/database", editable: false)
    )

    let expectedURL = "/admin-console/database/user%2Fevents/row%2F1%20a%3Fx"
    let tbody = try XCTUnwrap(elements(in: view.build()).first { $0.tag == "tbody" })
    let row = try XCTUnwrap(tbody.children.compactMap { $0 as? DOM.Element }.first { $0.tag == "tr" })
    XCTAssertEqual(attribute("data-url", in: row), expectedURL)
    XCTAssertTrue(hasClass("table-row-link", in: row))
    let link = try XCTUnwrap(elements(in: row).first { $0.tag == "a" })
    XCTAssertEqual(attribute("href", in: link), expectedURL)
    XCTAssertEqual(text(in: link), "1")
  }

  func testUsersViewRendersKeyboardAccessibleEncodedDetailLinksAndOmitsKeylessRows() throws {
    let view = UsersView(
      users: [
        UserRow(id: "usr/42 a", username: "alice", role: "Admin", status: "Active"),
        UserRow(id: "", username: "ghost", role: "User", status: "Inactive"),
      ],
      config: UsersViewConfig(baseURL: "/admin-console/users")
    )

    let tbody = try XCTUnwrap(elements(in: view.build()).first { $0.tag == "tbody" })
    let rows = tbody.children.compactMap { $0 as? DOM.Element }.filter { $0.tag == "tr" }
    XCTAssertEqual(rows.count, 2)

    let expectedURL = "/admin-console/users/usr%2F42%20a"
    XCTAssertEqual(attribute("data-row-id", in: rows[0]), "usr/42 a")
    XCTAssertEqual(attribute("data-url", in: rows[0]), expectedURL)
    XCTAssertTrue(hasClass("table-row-link", in: rows[0]))
    let link = try XCTUnwrap(elements(in: rows[0]).first { $0.tag == "a" })
    XCTAssertEqual(attribute("href", in: link), expectedURL)
    XCTAssertEqual(text(in: link), "alice")

    XCTAssertNil(attribute("data-row-id", in: rows[1]))
    XCTAssertEqual(attribute("data-row-actionable", in: rows[1]), "false")
    XCTAssertEqual(attribute("data-url", in: rows[1]) ?? "", "")
    XCTAssertFalse(hasClass("table-row-link", in: rows[1]))
    XCTAssertTrue(elements(in: rows[1]).filter { $0.tag == "a" }.isEmpty)
    XCTAssertTrue(elements(in: rows[1]).filter { $0.tag == "input" && attribute("name", in: $0) == "row-selection" }.isEmpty)
  }

  // MARK: - Admin custom selects associate combobox with visible label & listbox

  func testAdminFieldRendererSelectAssociatesComboboxWithLabelAndListbox() throws {
    let requiredField = FieldConfig(
      name: "role",
      label: "Role",
      fieldType: .select,
      required: true,
      helpText: "Account permission level",
      options: [("admin", "Admin"), ("user", "User")]
    )
    let requiredNodes = AdminFieldRenderer.render(requiredField, value: "admin")
    let requiredElements = requiredNodes.flatMap { elements(in: $0) }

    let label = try XCTUnwrap(
      requiredElements.first { hasClass("label-control", in: $0) }
        ?? requiredElements.first { hasClass("label-text", in: $0) }
    )
    let labelID = try XCTUnwrap(attribute("id", in: label))
    XCTAssertFalse(labelID.isEmpty)
    XCTAssertNil(attribute("for", in: label), "Non-labelable <div role='combobox'> must not be targeted by <label for>")

    let combobox = try XCTUnwrap(requiredElements.first { attribute("role", in: $0) == "combobox" })
    XCTAssertEqual(attribute("id", in: combobox), "field-role")
    XCTAssertEqual(attribute("aria-labelledby", in: combobox), labelID)
    XCTAssertEqual(attribute("aria-describedby", in: combobox), "field-role-help-text")
    XCTAssertEqual(attribute("aria-required", in: combobox), "true")

    let listbox = try XCTUnwrap(requiredElements.first { attribute("role", in: $0) == "listbox" })
    let listboxID = try XCTUnwrap(attribute("id", in: listbox))
    XCTAssertFalse(listboxID.isEmpty)
    XCTAssertEqual(attribute("aria-controls", in: combobox), listboxID)
    XCTAssertEqual(attribute("aria-labelledby", in: listbox), labelID)

    // Optional select without help text omits aria-describedby and aria-required.
    let optionalField = FieldConfig.select(
      "status",
      label: "Status",
      options: [("open", "Open"), ("closed", "Closed")],
      required: false
    )
    let optionalElements = AdminFieldRenderer.render(optionalField, value: "").flatMap { elements(in: $0) }
    let optionalLabel = try XCTUnwrap(
      optionalElements.first { hasClass("label-control", in: $0) }
        ?? optionalElements.first { hasClass("label-text", in: $0) }
    )
    let optionalLabelID = try XCTUnwrap(attribute("id", in: optionalLabel))
    let optionalListbox = try XCTUnwrap(optionalElements.first { attribute("role", in: $0) == "listbox" })
    let optionalListboxID = try XCTUnwrap(attribute("id", in: optionalListbox))
    let optionalCombobox = try XCTUnwrap(optionalElements.first { attribute("role", in: $0) == "combobox" })
    XCTAssertEqual(attribute("aria-labelledby", in: optionalCombobox), optionalLabelID)
    XCTAssertEqual(attribute("aria-controls", in: optionalCombobox), optionalListboxID)
    XCTAssertNil(attribute("aria-describedby", in: optionalCombobox))
    XCTAssertNil(attribute("aria-required", in: optionalCombobox))
  }

  // MARK: - P2-08B: TableRowCreatorView styles match rendered FieldView markup

  func testTableRowCreatorHasNoOrphanedFieldGroupSelectorAndRendersFieldView() throws {
    var builtNode: DOM.Node?
    let sheets = HTMLGlobalStyle.collecting {
      builtNode = TableRowCreatorView(
        tableName: "articles",
        data: FormData(),
        columns: ["id", "title", "description"]
      ).build()
    }.currentStyleSheets()

    let root = try XCTUnwrap(builtNode)
    let all = elements(in: root)
    XCTAssertFalse(all.filter { hasClass("field-view", in: $0) }.isEmpty)
    XCTAssertFalse(all.filter { hasClass("label-view", in: $0) }.isEmpty)
    XCTAssertTrue(all.filter { hasClass("field-group", in: $0) }.isEmpty)

    let css = sheets.map(\.css).joined(separator: "\n")
    XCTAssertFalse(css.contains(".field-group"), "Obsolete .field-group selector must not be emitted")

    // Root padding must match TableRowEditorView (no extra padding on .table-row-creator-view).
    let rootRule = try XCTUnwrap(
      css.components(separatedBy: "}").first { $0.contains(".table-row-creator-view {") || $0.contains(".table-row-creator-view{") },
      "Expected .table-row-creator-view root CSS rule"
    )
    XCTAssertFalse(rootRule.contains("padding:"), "TableRowCreatorView must not apply outer padding: \(rootRule)")

    for expectedClass in [
      "table-row-creator-view",
      "table-editor-header",
      "table-editor-title",
      "table-editor-subtitle",
      "table-editor-form",
      "form-actions",
    ] {
      XCTAssertTrue(
        all.contains { hasClass(expectedClass, in: $0) },
        "Expected rendered DOM element with class .\(expectedClass)"
      )
    }
  }

  func testExplicitlyEmptyMultiValuesDoNotResurrectScalarOrDefaultValues() throws {
    struct TaggedAdmin: ModelAdmin {
      let modelName = "Entry"
      let modelNamePlural = "Entries"
      let listFields = ["tags"]
      var editFields: [FieldConfig] {
        [
          FieldConfig(
            name: "tags",
            label: "Tags",
            fieldType: .tags,
            defaultValue: "default-tag"
          ),
          FieldConfig(
            name: "roles",
            label: "Roles",
            fieldType: .multiSelect,
            options: [("admin", "Admin"), ("editor", "Editor"), ("viewer", "Viewer")],
            defaultValue: "viewer"
          ),
        ]
      }
    }

    let clearedData = FormData(
      id: "row-1",
      values: ["tags": "old", "roles": "admin"],
      multiValues: ["tags": [], "roles": []]
    )
    XCTAssertEqual(clearedData.valuesList(for: "tags", defaultValue: "default-tag"), [])
    XCTAssertEqual(clearedData.valuesList(for: "roles", defaultValue: "viewer"), [])

    let absentMultiData = FormData(values: [:], multiValues: [:])
    XCTAssertEqual(absentMultiData.valuesList(for: "tags", defaultValue: "default-tag"), ["default-tag"])

    let admin = AnyModelAdmin(TaggedAdmin())

    // Creator view must not resurrect scalar or default values when multiValues is explicitly empty.
    let creatorElements = elements(
      in: TableRowCreatorView(tableName: "entries", data: clearedData, admin: admin).build()
    )
    let creatorTagInputs = creatorElements.filter {
      $0.tag == "input" && attribute("type", in: $0) == "hidden" && attribute("name", in: $0) == "tags"
    }
    XCTAssertTrue(creatorTagInputs.isEmpty, "Cleared tags must not resurrect old or default values in creator")
    let creatorSelectedRoles = creatorElements.filter {
      $0.tag == "option" && attribute("selected", in: $0) != nil
    }
    XCTAssertTrue(creatorSelectedRoles.isEmpty, "Cleared multiselect must not resurrect old or default values in creator")

    // Editor view rendering and initial snapshot must both reflect the explicitly empty list.
    let editorRoot = TableRowEditorView(tableName: "entries", data: clearedData, admin: admin).build()
    let editorElements = elements(in: editorRoot)
    let tagsColKey = AdminRowEditForm.columnKey("tags")
    let editorTagInputs = editorElements.filter {
      $0.tag == "input" && attribute("type", in: $0) == "hidden" && attribute("name", in: $0) == tagsColKey
    }
    XCTAssertTrue(editorTagInputs.isEmpty, "Cleared tags must not resurrect old or default values in editor")
    let editorSelectedRoles = editorElements.filter {
      $0.tag == "option" && attribute("selected", in: $0) != nil
    }
    XCTAssertTrue(editorSelectedRoles.isEmpty, "Cleared multiselect must not resurrect old or default values in editor")

    let tagsFieldBlock = try XCTUnwrap(
      editorElements.first {
        hasClass("table-editor-field-block", in: $0) && attribute("data-column-seg", in: $0) == "tags"
      }
    )
    let expectedEmptySnapshot = TableRowEditorSnapshot.encodeInitialAttribute(
      TableRowEditorSnapshot.encodeTagInputs(name: tagsColKey, tags: [])
    )
    XCTAssertEqual(attribute("data-initial-snapshot", in: tagsFieldBlock), expectedEmptySnapshot)

    // Absent multiValues still falls back to scalar or field default.
    let scalarFallbackElements = elements(
      in: TableRowCreatorView(
        tableName: "entries",
        data: FormData(values: ["tags": "fallback"], multiValues: [:]),
        admin: admin
      ).build()
    )
    let fallbackTags = scalarFallbackElements
      .filter { $0.tag == "input" && attribute("type", in: $0) == "hidden" && attribute("name", in: $0) == "tags" }
      .compactMap { attribute("value", in: $0) }
    XCTAssertEqual(fallbackTags, ["fallback"])
  }

  func testAdminOperationGateRejectsStaleGenerationAndDisconnectedRoot() {
    var gate = AdminOperationGate()
    let first = gate.begin()
    XCTAssertTrue(gate.isCurrent(first, isConnected: true))
    XCTAssertFalse(gate.isCurrent(first, isConnected: false))

    let second = gate.begin()
    XCTAssertNotEqual(first, second)
    XCTAssertFalse(gate.isCurrent(first, isConnected: true))
    XCTAssertTrue(gate.isCurrent(second, isConnected: true))

    gate.invalidate()
    XCTAssertFalse(gate.isCurrent(second, isConnected: true))
  }
}
