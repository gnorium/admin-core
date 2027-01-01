import DOMBuilder
import HTMLBuilder
import WebTypes
import XCTest

@testable import AdminCore

/// Unit tests for AdminCore views and mutation response checks:
/// - TableRowEditorView hidden `_row_version` optimistic concurrency token
/// - TableRowDetailsView & TableRowEditorView SQL `NULL` vs `""` vs whitespace separation
/// - TableRowEditorView & TableBrowserView custom non-`id` primary key handling
/// - Strict fetch response validation rejecting 200 HTML auth/MFA redirect bodies
final class TableRowEditorAndFetchValidationTests: XCTestCase {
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

  // MARK: - TableRowDetailsView distinguishes SQL NULL, empty string "", and whitespace

  func testTableRowDetailsDistinguishesNullEmptyStringAndWhitespace() throws {
    let view = TableRowDetailsView(
      tableName: "feature_flag_allowed_users",
      columns: ["id", "null_note", "empty_note", "spaces_note", "text_note"],
      rowData: [
        "id": "row-1",
        "null_note": "",
        "empty_note": "",
        "spaces_note": "   ",
        "text_note": "hello",
      ],
      rowID: "row-1",
      nullColumns: ["null_note"]
    )

    let root = view.build()
    let fields = elements(in: root).filter { hasClass("row-detail-field", in: $0) }
    XCTAssertEqual(fields.count, 5)

    // null_note -> .row-detail-null with "NULL"
    let nullSpan = try XCTUnwrap(elements(in: fields[1]).first { hasClass("row-detail-null", in: $0) })
    XCTAssertEqual(text(in: nullSpan), "NULL")
    XCTAssertTrue(elements(in: fields[1]).filter { hasClass("row-detail-empty", in: $0) }.isEmpty)

    // empty_note -> .row-detail-empty with "\"\"" (never mislabeled NULL)
    let emptySpan = try XCTUnwrap(elements(in: fields[2]).first { hasClass("row-detail-empty", in: $0) })
    XCTAssertEqual(text(in: emptySpan), "\"\"")
    XCTAssertTrue(elements(in: fields[2]).filter { hasClass("row-detail-null", in: $0) }.isEmpty)

    // spaces_note -> .row-detail-value preserving exact whitespace
    let spacesSpan = try XCTUnwrap(elements(in: fields[3]).first { hasClass("row-detail-value", in: $0) })
    XCTAssertEqual(text(in: spacesSpan), "   ")
    XCTAssertTrue(elements(in: fields[3]).filter { hasClass("row-detail-null", in: $0) }.isEmpty)

    // text_note -> .row-detail-value with "hello"
    let textSpan = try XCTUnwrap(elements(in: fields[4]).first { hasClass("row-detail-value", in: $0) })
    XCTAssertEqual(text(in: textSpan), "hello")
  }

  // MARK: - TableRowEditorView disjoint namespaces & custom PK

  func testTableRowEditorRendersRowVersionNullCheckboxesAndCustomPrimaryKeyOnly() throws {
    let view = TableRowEditorView(
      tableName: "chinese_public_holidays",
      columns: ["year", "id", "source_url", "note", "empty_note"],
      rowData: [
        "year": "2026",
        "id": "custom-non-pk-id",
        "source_url": "https://example.org/2026.json",
        "note": "",
        "empty_note": "",
      ],
      rowID: "2026",
      nullColumns: ["note"],
      nullableColumns: ["note", "empty_note", "year"],
      rowVersion: "deadbeef0123456789abcdef",
      config: TableBrowserConfig(primaryKey: "year")
    )

    let root = view.build()
    let all = elements(in: root)

    // Hidden __gnorium_meta[row_version] input carries exact optimistic concurrency token.
    let versionInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.metaRowVersion }
    )
    XCTAssertEqual(attribute("type", in: versionInput), "hidden")
    XCTAssertEqual(attribute("value", in: versionInput), "deadbeef0123456789abcdef")

    // Hidden __gnorium_meta[id] and __gnorium_meta[changed] are always emitted.
    let idMetaInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.metaID }
    )
    XCTAssertEqual(attribute("value", in: idMetaInput), "2026")
    let changedInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.metaChanged }
    )
    XCTAssertEqual(attribute("value", in: changedInput), "")
    XCTAssertNotNil(
      attribute("disabled", in: changedInput),
      "__gnorium_meta[changed] must stay disabled in SSR until client hydration installs tracking"
    )

    // Legacy colliding `_row_version` / `_null_*` keys are completely removed.
    XCTAssertNil(all.first { attribute("name", in: $0) == "_row_version" })
    XCTAssertNil(all.first { attribute("name", in: $0) == "_null_note" })

    // Configured PK (`year`) is read-only; non-PK `id` remains editable!
    let yearInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.columnKey("year") }
    )
    XCTAssertNotNil(attribute("readonly", in: yearInput), "Configured PK `year` must be readonly")

    let idInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.columnKey("id") }
    )
    XCTAssertNil(attribute("readonly", in: idInput), "Non-PK column named `id` must remain editable when primaryKey is `year`")

    // Nullable non-PK `note` (currently NULL) renders checked `__gnorium_null[note]` checkbox
    // and disables the paired value control so typing cannot silently save NULL instead.
    let noteInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.columnKey("note") }
    )
    XCTAssertNotNil(attribute("disabled", in: noteInput), "Initially NULL raw field must render disabled")
    let nullNoteCheckbox = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.nullKey("note") }
    )
    XCTAssertEqual(attribute("type", in: nullNoteCheckbox), "checkbox")
    XCTAssertEqual(attribute("value", in: nullNoteCheckbox), "1")
    XCTAssertNotNil(attribute("checked", in: nullNoteCheckbox))

    // Nullable non-PK `empty_note` (currently "") renders enabled value input and UNCHECKED checkbox.
    let emptyNoteInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.columnKey("empty_note") }
    )
    XCTAssertNil(attribute("disabled", in: emptyNoteInput), "Non-NULL empty raw field must remain enabled")
    let emptyNoteCheckbox = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.nullKey("empty_note") }
    )
    XCTAssertEqual(attribute("type", in: emptyNoteCheckbox), "checkbox")
    XCTAssertNil(attribute("checked", in: emptyNoteCheckbox))

    // Non-nullable `source_url` and PK `year` must NOT render `__gnorium_null[*]` checkboxes.
    XCTAssertNil(all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.nullKey("source_url") })
    XCTAssertNil(all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.nullKey("year") })
  }

  // MARK: - Fetch mutation response validation rejects HTML redirects & unexpected 2xx

  func testAdminFetchResponseCheckAcceptsOnlyStrictJSONContractOr204() {
    let jsonCT = "application/json; charset=utf-8"

    // Moderation responses — valid
    XCTAssertTrue(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 204, body: "", contentType: nil, redirected: false
      )
    )
    XCTAssertTrue(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"00000000-0000-0000-0000-000000000001","status":"suspended","succeeded":true}"#,
        contentType: "application/json",
        redirected: false
      )
    )
    XCTAssertTrue(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"00000000-0000-0000-0000-000000000001","username":"alice","succeeded":true,"action":"suspend","status":"suspended","sessionsRevoked":2}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertTrue(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #" { "userID" : "u" , "status" : "suspended" , "succeeded" : true } "#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertTrue(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: " \n\t{ \"userID\" : \"u\" , \"status\" : \"suspended\" , \"succeeded\" : \n true }\t ",
        contentType: jsonCT,
        redirected: false
      )
    )

    // Moderation responses — redirected (even on 204) and non-JSON/nil Content-Type on 200 rejected
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 204, body: "", contentType: nil, redirected: true
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"suspended","succeeded":true}"#,
        contentType: jsonCT,
        redirected: true
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"suspended","succeeded":true}"#,
        contentType: "text/html; charset=utf-8",
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"suspended","succeeded":true}"#,
        contentType: nil,
        redirected: false
      )
    )

    // Moderation responses — HTML redirects, non-200/204 statuses, empty/non-object bodies
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: "<!DOCTYPE html><html><head><title>Sign in</title></head><body>status userID</body></html>",
        contentType: "text/html",
        redirected: false
      )
    )
    XCTAssertFalse(AdminFetchResponseCheck.isModerationSuccess(status: 200, body: "", contentType: jsonCT, redirected: false))
    XCTAssertFalse(AdminFetchResponseCheck.isModerationSuccess(status: 200, body: "{}", contentType: jsonCT, redirected: false))
    XCTAssertFalse(AdminFetchResponseCheck.isModerationSuccess(status: 200, body: "[]", contentType: jsonCT, redirected: false))
    XCTAssertFalse(AdminFetchResponseCheck.isModerationSuccess(status: 200, body: "true", contentType: jsonCT, redirected: false))
    XCTAssertFalse(AdminFetchResponseCheck.isModerationSuccess(status: 303, body: "", contentType: nil, redirected: false))
    XCTAssertFalse(AdminFetchResponseCheck.isModerationSuccess(status: 401, body: #"{"error":true}"#, contentType: jsonCT, redirected: false))
    XCTAssertFalse(AdminFetchResponseCheck.isModerationSuccess(status: 403, body: #"{"error":true}"#, contentType: jsonCT, redirected: false))

    // Moderation responses — compact & whitespace-varied succeeded: false
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"00000000-0000-0000-0000-000000000001","status":"failed","succeeded":false}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"failed","succeeded": false}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"failed","succeeded" : false}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: "{\"userID\":\"u\",\"status\":\"failed\",\"succeeded\" : \n false}",
        contentType: jsonCT,
        redirected: false
      )
    )

    // Moderation responses — missing, wrongly typed, empty, or duplicate fields
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"suspended"}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"suspended","succeeded":"true"}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"suspended","succeeded":1}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"suspended","succeeded":null}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":123,"status":"suspended","succeeded":true}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"","status":"suspended","succeeded":true}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"","succeeded":true}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":null,"succeeded":true}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"suspended","succeeded":true,"succeeded":false}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"suspended","succeeded":true,"succeeded":true}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","userID":"u2","status":"suspended","succeeded":true}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"suspended","status":"active","succeeded":true}"#,
        contentType: jsonCT,
        redirected: false
      )
    )

    // Moderation responses — truncated JSON, trailing garbage, nested & string spoofs
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"suspended","succeeded":true"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"userID":"u","status":"suspended","succeeded":true} trailing"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"nested":{"userID":"u","status":"ok","succeeded":true}}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isModerationSuccess(
        status: 200,
        body: #"{"message":"{\"userID\":\"u\",\"status\":\"suspended\",\"succeeded\":true}"}"#,
        contentType: jsonCT,
        redirected: false
      )
    )

    // Row deletion responses — valid strict HTTP 200 JSON contract
    XCTAssertTrue(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["2026"]}"#,
        requestedIDs: ["2026"],
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertTrue(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount": 0, "deletedIDs": []}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertTrue(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount": 2, "deletedIDs": ["a", "b"]}"#,
        requestedIDs: ["b", "a"],
        contentType: jsonCT,
        redirected: false
      )
    )

    // Row deletion responses — 204, missing deletedIDs, count mismatch, non-JSON, redirected
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 204, body: "", contentType: nil, redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount": 1}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount": 2, "deletedIDs": ["a"]}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["2026"]}"#,
        contentType: "text/html; charset=utf-8",
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["2026"]}"#,
        contentType: nil,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["2026"]}"#,
        contentType: jsonCT,
        redirected: true
      )
    )

    // Row deletion responses — HTML redirects, non-200/204 statuses, empty/non-object bodies
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: "<!DOCTYPE html><html><body>Verify authentication deletedCount</body></html>",
        contentType: "text/html",
        redirected: false
      )
    )
    XCTAssertFalse(AdminFetchResponseCheck.isDeleteRowsSuccess(status: 200, body: "", contentType: jsonCT, redirected: false))
    XCTAssertFalse(AdminFetchResponseCheck.isDeleteRowsSuccess(status: 200, body: "{}", contentType: jsonCT, redirected: false))
    XCTAssertFalse(AdminFetchResponseCheck.isDeleteRowsSuccess(status: 200, body: "[]", contentType: jsonCT, redirected: false))
    XCTAssertFalse(AdminFetchResponseCheck.isDeleteRowsSuccess(status: 401, body: #"{"deletedCount":1}"#, contentType: jsonCT, redirected: false))
    XCTAssertFalse(AdminFetchResponseCheck.isDeleteRowsSuccess(status: 403, body: #"{"deletedCount":1}"#, contentType: jsonCT, redirected: false))

    // Row deletion responses — truncated JSON, trailing garbage, nested & string spoofs
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["a"]"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1} trailing"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"nested":{"deletedCount":1}}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"message":"{\"deletedCount\":1,\"deletedIDs\":[\"a\"]}"}"#,
        contentType: jsonCT,
        redirected: false
      )
    )

    // Row deletion responses — wrongly typed, non-integer, overflow, or duplicate fields
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":"1"}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":true}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":-1}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1.5}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1e2}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":01}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":99999999999999999999999999999}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":null}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":"not-array"}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":null}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":[123]}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["a",null]}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedCount":1}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
    XCTAssertFalse(
      AdminFetchResponseCheck.isDeleteRowsSuccess(
        status: 200,
        body: #"{"deletedCount":1,"deletedIDs":["a"],"deletedIDs":["b"]}"#,
        contentType: jsonCT,
        redirected: false
      )
    )
  }

  func testAdminFetchErrorMessagesCoverAuthUnexpectedAndPartialBatchStates() {
    XCTAssertEqual(
      AdminFetchErrorMessage.rowDelete(status: 403),
      "Authentication or MFA verification is required to delete this row (HTTP 403)."
    )
    XCTAssertEqual(
      AdminFetchErrorMessage.rowDelete(status: 200),
      "Could not delete row: unexpected server response (re-authenticate and try again)."
    )
    XCTAssertEqual(
      AdminFetchErrorMessage.rowDelete(status: 500),
      "Could not delete row (HTTP 500)."
    )

    XCTAssertEqual(
      AdminFetchErrorMessage.itemsDelete(status: 401),
      "Authentication or MFA verification is required to delete items (HTTP 401)."
    )
    XCTAssertEqual(
      AdminFetchErrorMessage.itemsDelete(status: 200),
      "Could not delete items: unexpected server response (re-authenticate and try again)."
    )
    XCTAssertEqual(
      AdminFetchErrorMessage.itemsDelete(status: 502),
      "Could not delete items (HTTP 502)."
    )

    XCTAssertEqual(
      AdminFetchErrorMessage.userModeration(label: "Suspend", status: 401, completedCount: 0),
      "Suspend requires active administrator authentication (HTTP 401)."
    )
    XCTAssertEqual(
      AdminFetchErrorMessage.userModeration(label: "Ban", status: 200, completedCount: 1),
      "Ban failed: unexpected server response (re-authenticate and try again). 1 earlier user succeeded and was deselected."
    )
    XCTAssertEqual(
      AdminFetchErrorMessage.userModeration(label: "Suspend", status: 500, completedCount: 3),
      "Suspend failed (HTTP 500). 3 earlier users succeeded and were deselected."
    )
  }

  // MARK: - Immutable SSR baselines & pre-hydration edit preservation

  private struct RichFieldsAdmin: ModelAdmin {
    let modelName = "Entry"
    let modelNamePlural = "Entries"
    let urlPath = "entries"
    let listFields = ["id", "status"]
    var editFields: [FieldConfig] {
      [
        FieldConfig(name: "id", label: "ID", fieldType: .text, readOnly: true),
        FieldConfig(name: "token", label: "Token", fieldType: .hidden),
        .select("status", label: "Status", options: [("draft", "Draft"), ("live", "Live")]),
        .tags("tags", label: "Tags"),
        .tags("empty_tags", label: "Empty Tags"),
        .checkbox("published", label: "Published"),
      ]
    }
  }

  func testTableRowEditorDisablesChangedMetadataInSSRAndEmitsImmutableBaselines() throws {
    let root = TableRowEditorView(
      tableName: "entries",
      data: FormData(
        id: "e-1",
        values: [
          "id": "e-1",
          "token": "abc-123",
          "status": "draft",
          "published": "true",
        ],
        multiValues: [
          "tags": ["café", "prose"],
          "empty_tags": [],
        ]
      ),
      admin: AnyModelAdmin(RichFieldsAdmin())
    ).build()

    let all = elements(in: root)
    let changedInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.metaChanged }
    )
    XCTAssertNotNil(attribute("disabled", in: changedInput))

    let blocks = all.filter { hasClass("table-editor-field-block", in: $0) }
    func block(forSeg seg: String) throws -> DOM.Element {
      try XCTUnwrap(blocks.first { attribute("data-column-seg", in: $0) == seg })
    }

    // Hidden, select, and tags blocks carry immutable Base64-encoded initial snapshots.
    let tokenAttr = try XCTUnwrap(attribute("data-initial-snapshot", in: try block(forSeg: "token")))
    XCTAssertEqual(
      TableRowEditorSnapshot.decodeInitialAttribute(tokenAttr),
      TableRowEditorSnapshot.encodeInput(name: AdminRowEditForm.columnKey("token"), value: "abc-123")
    )

    let statusAttr = try XCTUnwrap(attribute("data-initial-snapshot", in: try block(forSeg: "status")))
    XCTAssertEqual(
      TableRowEditorSnapshot.decodeInitialAttribute(statusAttr),
      TableRowEditorSnapshot.encodeInput(name: AdminRowEditForm.columnKey("status"), value: "draft")
    )

    let tagsAttr = try XCTUnwrap(attribute("data-initial-snapshot", in: try block(forSeg: "tags")))
    XCTAssertEqual(
      TableRowEditorSnapshot.decodeInitialAttribute(tagsAttr),
      TableRowEditorSnapshot.encodeTagInputs(name: AdminRowEditForm.columnKey("tags"), tags: ["café", "prose"])
    )

    let emptyTagsAttr = try XCTUnwrap(attribute("data-initial-snapshot", in: try block(forSeg: "empty_tags")))
    XCTAssertEqual(TableRowEditorSnapshot.decodeInitialAttribute(emptyTagsAttr), "")

    // Dirty detection compares current values against immutable baselines by exact UTF-8 bytes.
    let colAKey = AdminRowEditForm.columnKey("col_a")
    let colBKey = AdminRowEditForm.columnKey("col_b")
    let baseA = TableRowEditorSnapshot.encodeInput(name: colAKey, value: "original")
    let editedA = TableRowEditorSnapshot.encodeInput(name: colAKey, value: "pre-hydration-edit")
    let baseB = TableRowEditorSnapshot.encodeInput(name: colBKey, value: "\u{00E9}")
    let nfdB = TableRowEditorSnapshot.encodeInput(name: colBKey, value: "e\u{0301}")

    XCTAssertEqual(
      TableRowEditorSnapshot.dirtySegments([
        (seg: "col_a", baseline: baseA, current: editedA),
        (seg: "col_b", baseline: baseB, current: baseB),
      ]),
      "col_a"
    )
    XCTAssertEqual(
      TableRowEditorSnapshot.dirtySegments([
        (seg: "col_a", baseline: baseA, current: editedA),
        (seg: "col_b", baseline: baseB, current: nfdB),
      ]),
      "col_a,col_b"
    )
    XCTAssertEqual(
      TableRowEditorSnapshot.dirtySegments([
        (seg: "col_a", baseline: baseA, current: baseA),
        (seg: "col_b", baseline: baseB, current: baseB),
      ]),
      ""
    )
  }

  // MARK: - Nullable raw fields disable value controls while NULL is checked

  func testTableRowEditorDisablesNullInputAndTextAreaAndTracksNullableTransitions() throws {
    let root = TableRowEditorView(
      tableName: "notes",
      columns: ["id", "summary", "description", "active_note", "unmanaged_null"],
      rowData: [
        "id": "1",
        "summary": "",
        "description": "",
        "active_note": "present",
        "unmanaged_null": "",
      ],
      rowID: "1",
      nullColumns: ["summary", "description", "unmanaged_null"],
      nullableColumns: ["summary", "description", "active_note"]
    ).build()

    let all = elements(in: root)

    // Initially NULL single-line input renders disabled with .text-input-disabled wrapper.
    let summaryInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.columnKey("summary") }
    )
    XCTAssertNotNil(attribute("disabled", in: summaryInput))
    let summaryBlock = try XCTUnwrap(
      all.first { hasClass("table-editor-field-block", in: $0) && attribute("data-column-seg", in: $0) == "summary" }
    )
    XCTAssertNotNil(elements(in: summaryBlock).first { hasClass("text-input-disabled", in: $0) })

    // Initially NULL textarea (`description`) renders disabled with .text-area-disabled wrapper.
    let descriptionArea = try XCTUnwrap(
      all.first { $0.tag == "textarea" && attribute("name", in: $0) == AdminRowEditForm.columnKey("description") }
    )
    XCTAssertNotNil(attribute("disabled", in: descriptionArea))
    let descriptionBlock = try XCTUnwrap(
      all.first { hasClass("table-editor-field-block", in: $0) && attribute("data-column-seg", in: $0) == "description" }
    )
    XCTAssertNotNil(elements(in: descriptionBlock).first { hasClass("text-area-disabled", in: $0) })

    // Non-NULL nullable column remains enabled.
    let activeInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.columnKey("active_note") }
    )
    XCTAssertNil(attribute("disabled", in: activeInput))

    // Column without a NULL toggle is never stranded disabled.
    let unmanagedInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.columnKey("unmanaged_null") }
    )
    XCTAssertNil(attribute("disabled", in: unmanagedInput))

    // Snapshot semantics: checked NULL ignores preserved disabled draft; unchecking marks dirty.
    let colKey = AdminRowEditForm.columnKey("summary")
    let nullKey = AdminRowEditForm.nullKey("summary")
    let initialNull = TableRowEditorSnapshot.rawNullableBlockSnapshot(
      columnName: colKey, nullToggleName: nullKey, value: "", isTextArea: false, isNull: true
    )
    let uncheckedEmpty = TableRowEditorSnapshot.rawNullableBlockSnapshot(
      columnName: colKey, nullToggleName: nullKey, value: "", isTextArea: false, isNull: false
    )
    let uncheckedTyped = TableRowEditorSnapshot.rawNullableBlockSnapshot(
      columnName: colKey, nullToggleName: nullKey, value: "draft", isTextArea: false, isNull: false
    )
    let recheckedWithDraft = TableRowEditorSnapshot.rawNullableBlockSnapshot(
      columnName: colKey, nullToggleName: nullKey, value: "draft", isTextArea: false, isNull: true
    )
    XCTAssertNotEqual(initialNull, uncheckedEmpty)
    XCTAssertNotEqual(initialNull, uncheckedTyped)
    XCTAssertNotEqual(uncheckedEmpty, uncheckedTyped)
    XCTAssertEqual(initialNull, recheckedWithDraft)
  }

  // MARK: - Partial bulk moderation progress & outcome reconciliation

  func testUsersBulkModerationProgressExcludesSucceededTargetsOnRetryAndFormatsOutcomes() {
    var progress = UsersBulkModerationProgress(targetIDs: ["user-a", "user-b", "user-c", "user-b"])
    XCTAssertEqual(progress.targetIDs, ["user-a", "user-b", "user-c"])
    XCTAssertEqual(progress.currentTargetID, "user-a")
    XCTAssertEqual(progress.completedCount, 0)
    XCTAssertEqual(progress.remainingIDs, ["user-a", "user-b", "user-c"])

    // User A succeeds, then User B fails -> only B and C remain for retry.
    progress.recordSuccess(for: "user-a")
    XCTAssertEqual(progress.succeededIDs, ["user-a"])
    XCTAssertEqual(progress.completedCount, 1)
    XCTAssertEqual(progress.currentTargetID, "user-b")
    XCTAssertEqual(progress.remainingIDs, ["user-b", "user-c"])

    // Retry starts from remaining selection `[user-b, user-c]` and never repeats `user-a`.
    var retry = UsersBulkModerationProgress(targetIDs: progress.remainingIDs)
    XCTAssertEqual(retry.currentTargetID, "user-b")
    retry.recordSuccess(for: "user-b")
    retry.recordSuccess(for: "user-c")
    XCTAssertNil(retry.currentTargetID)
    XCTAssertTrue(retry.remainingIDs.isEmpty)

    // Strict moderation outcome parsing extracts status and optional role.
    let parsedSuspend = AdminFetchResponseCheck.parseModerationSuccess(
      status: 200,
      body: #"{"userID":"u1","status":"suspended","role":"contributor","succeeded":true}"#,
      contentType: "application/json; charset=utf-8",
      redirected: false
    )
    XCTAssertEqual(
      parsedSuspend,
      AdminFetchResponseCheck.ModerationOutcome(userID: "u1", status: "suspended", role: "contributor")
    )

    let parsedNullRole = AdminFetchResponseCheck.parseModerationSuccess(
      status: 200,
      body: #"{"userID":"u2","status":"banned","role":null,"succeeded":true}"#,
      contentType: "application/json",
      redirected: false
    )
    XCTAssertEqual(
      parsedNullRole,
      AdminFetchResponseCheck.ModerationOutcome(userID: "u2", status: "banned", role: nil)
    )

    let parsedNoContent = AdminFetchResponseCheck.parseModerationSuccess(
      status: 204, body: "", contentType: nil, redirected: false
    )
    XCTAssertEqual(
      parsedNoContent,
      AdminFetchResponseCheck.ModerationOutcome(userID: nil, status: nil, role: nil)
    )

    // Status and role display mapping.
    XCTAssertEqual(UsersBulkModerationProgress.displayStatus(outcomeStatus: "suspended", action: "suspend"), "Suspended")
    XCTAssertEqual(UsersBulkModerationProgress.displayStatus(outcomeStatus: "banned", action: "ban"), "Banned")
    XCTAssertEqual(UsersBulkModerationProgress.displayStatus(outcomeStatus: "unsuspended", action: "unsuspend"), "Active")
    XCTAssertNil(UsersBulkModerationProgress.displayStatus(outcomeStatus: "updated", action: "role"))
    XCTAssertEqual(UsersBulkModerationProgress.displayStatus(outcomeStatus: nil, action: "suspend"), "Suspended")
    XCTAssertEqual(UsersBulkModerationProgress.displayStatus(outcomeStatus: nil, action: "ban"), "Banned")
    XCTAssertEqual(UsersBulkModerationProgress.displayStatus(outcomeStatus: nil, action: "unsuspend"), "Active")
    XCTAssertNil(UsersBulkModerationProgress.displayStatus(outcomeStatus: nil, action: "custom"))
    XCTAssertEqual(UsersBulkModerationProgress.displayRole(outcomeRole: "admin"), "Admin")
    XCTAssertEqual(UsersBulkModerationProgress.displayRole(outcomeRole: "contributor"), "Contributor")
    XCTAssertNil(UsersBulkModerationProgress.displayRole(outcomeRole: nil))
  }
}
