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

    // Nullable non-PK `note` (currently NULL) renders checked `__gnorium_null[note]` checkbox.
    let nullNoteCheckbox = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("name", in: $0) == AdminRowEditForm.nullKey("note") }
    )
    XCTAssertEqual(attribute("type", in: nullNoteCheckbox), "checkbox")
    XCTAssertEqual(attribute("value", in: nullNoteCheckbox), "1")
    XCTAssertNotNil(attribute("checked", in: nullNoteCheckbox))

    // Nullable non-PK `empty_note` (currently "") renders UNCHECKED `__gnorium_null[empty_note]` checkbox.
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
      "Ban failed: unexpected server response (re-authenticate and try again). 1 earlier user succeeded; reload to refresh statuses."
    )
    XCTAssertEqual(
      AdminFetchErrorMessage.userModeration(label: "Suspend", status: 500, completedCount: 3),
      "Suspend failed (HTTP 500). 3 earlier users succeeded; reload to refresh statuses."
    )
  }
}
