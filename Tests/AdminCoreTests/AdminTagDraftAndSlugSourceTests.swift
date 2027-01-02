import DOMBuilder
import Foundation
import HTMLBuilder
import WebTypes
import XCTest

@testable import AdminCore

final class AdminTagDraftAndSlugSourceTests: XCTestCase {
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

  // MARK: - Tag draft commit & required validation

  func testRequiredTagDraftCommitsTrimmedTagBeforeSubmission() {
    let outcome = AdminTagFieldDraftLogic.evaluateCommit(
      draft: "  lexicography  ",
      existingCommittedCount: 0,
      fieldName: "tags",
      isRequired: true,
      clearWhitespaceDraft: true
    )

    XCTAssertEqual(outcome.committedTag, "lexicography")
    XCTAssertEqual(outcome.committedCount, 1)
    XCTAssertFalse(outcome.requiresInput)
    XCTAssertTrue(outcome.isValidForSubmission)
    XCTAssertTrue(outcome.shouldClearDraft)
  }

  func testRequiredTagFieldRejectsWhitespaceOnlyDraftWhenNoTagsCommitted() {
    let whitespaceOnly = AdminTagFieldDraftLogic.evaluateCommit(
      draft: "   \t\n  ",
      existingCommittedCount: 0,
      fieldName: "tags",
      isRequired: true,
      clearWhitespaceDraft: true
    )

    XCTAssertNil(whitespaceOnly.committedTag)
    XCTAssertEqual(whitespaceOnly.committedCount, 0)
    XCTAssertTrue(whitespaceOnly.requiresInput)
    XCTAssertFalse(whitespaceOnly.isValidForSubmission)
    XCTAssertTrue(whitespaceOnly.shouldClearDraft)

    let empty = AdminTagFieldDraftLogic.evaluateCommit(
      draft: "",
      existingCommittedCount: 0,
      fieldName: "tags",
      isRequired: true,
      clearWhitespaceDraft: true
    )
    XCTAssertNil(empty.committedTag)
    XCTAssertTrue(empty.requiresInput)
    XCTAssertFalse(empty.isValidForSubmission)
    XCTAssertFalse(empty.shouldClearDraft)

    // When a required tag field already has a committed tag, a stray whitespace draft clears and stays valid.
    let withExisting = AdminTagFieldDraftLogic.evaluateCommit(
      draft: "   ",
      existingCommittedCount: 1,
      fieldName: "tags",
      isRequired: true,
      clearWhitespaceDraft: true
    )
    XCTAssertNil(withExisting.committedTag)
    XCTAssertEqual(withExisting.committedCount, 1)
    XCTAssertFalse(withExisting.requiresInput)
    XCTAssertTrue(withExisting.isValidForSubmission)
    XCTAssertTrue(withExisting.shouldClearDraft)
  }

  func testOptionalTagFieldCommitsDraftAndAcceptsBlankInput() {
    let withDraft = AdminTagFieldDraftLogic.evaluateCommit(
      draft: "chronicle",
      existingCommittedCount: 1,
      fieldName: "tags",
      isRequired: false,
      clearWhitespaceDraft: true
    )
    XCTAssertEqual(withDraft.committedTag, "chronicle")
    XCTAssertEqual(withDraft.committedCount, 2)
    XCTAssertFalse(withDraft.requiresInput)
    XCTAssertTrue(withDraft.isValidForSubmission)
    XCTAssertTrue(withDraft.shouldClearDraft)

    let blankOptional = AdminTagFieldDraftLogic.evaluateCommit(
      draft: "   ",
      existingCommittedCount: 0,
      fieldName: "tags",
      isRequired: false,
      clearWhitespaceDraft: true
    )
    XCTAssertNil(blankOptional.committedTag)
    XCTAssertEqual(blankOptional.committedCount, 0)
    XCTAssertFalse(blankOptional.requiresInput)
    XCTAssertTrue(blankOptional.isValidForSubmission)
    XCTAssertTrue(blankOptional.shouldClearDraft)

    // Empty field name refuses committing hidden inputs without a name.
    let missingName = AdminTagFieldDraftLogic.evaluateCommit(
      draft: "alpha",
      existingCommittedCount: 0,
      fieldName: "",
      isRequired: true,
      clearWhitespaceDraft: true
    )
    XCTAssertNil(missingName.committedTag)
    XCTAssertFalse(missingName.isValidForSubmission)
  }

  func testTagFieldRenderedMarkupCarriesRequiredMetadataAndHiddenInputs() throws {
    let requiredTags = FieldConfig(name: "keywords", label: "Keywords", fieldType: .tags, required: true)

    let emptyElements = AdminFieldRenderer.render(requiredTags, value: "", multiValues: [], isCreate: true)
      .flatMap { elements(in: $0) }
    let container = try XCTUnwrap(emptyElements.first { hasClass("admin-tags-field", in: $0) })
    XCTAssertEqual(attribute("data-field-name", in: container), "keywords")
    XCTAssertEqual(attribute("data-required", in: container), "true")
    XCTAssertEqual(attribute("data-readonly", in: container), "false")

    let draftInput = try XCTUnwrap(emptyElements.first { hasClass("admin-tags-input", in: $0) })
    XCTAssertNotNil(attribute("required", in: draftInput))
    XCTAssertNil(attribute("name", in: draftInput))

    // Once committed tags exist, the draft input omits `required` and hidden inputs carry the field name.
    let populatedElements = AdminFieldRenderer.render(
      requiredTags,
      value: "",
      multiValues: ["folio", "quarto"],
      isCreate: false
    ).flatMap { elements(in: $0) }
    let populatedDraft = try XCTUnwrap(populatedElements.first { hasClass("admin-tags-input", in: $0) })
    XCTAssertNil(attribute("required", in: populatedDraft))

    let hiddenValues = populatedElements
      .filter { $0.tag == "input" && attribute("type", in: $0) == "hidden" && attribute("name", in: $0) == "keywords" }
      .compactMap { attribute("value", in: $0) }
    XCTAssertEqual(hiddenValues, ["folio", "quarto"])
  }

  // MARK: - Slug generation targeting textarea and Markdown sources

  func testSlugFieldTargetsTextareaAndMarkdownSourceIDsInCreateForms() throws {
    for sourceType in [FieldType.textarea, FieldType.markdown] {
      let sourceField = FieldConfig(name: "summary", label: "Summary", fieldType: sourceType, required: true)
      let slugField = FieldConfig(
        name: "slug",
        label: "Slug",
        fieldType: .slug,
        required: true,
        slugSource: "summary"
      )

      let sourceElements = AdminFieldRenderer.render(sourceField, value: "", isCreate: true)
        .flatMap { elements(in: $0) }
      let textareaEl = try XCTUnwrap(sourceElements.first { $0.tag == "textarea" })
      XCTAssertEqual(attribute("id", in: textareaEl), "field-summary")

      let slugElements = AdminFieldRenderer.render(slugField, value: "", isCreate: true)
        .flatMap { elements(in: $0) }
      let slugInput = try XCTUnwrap(slugElements.first { $0.tag == "input" && attribute("name", in: $0) == "slug" })
      XCTAssertEqual(attribute("data-slug-source", in: slugInput), "summary")
      XCTAssertEqual(attribute("data-slug-source-id", in: slugInput), "field-summary")
      XCTAssertEqual(attribute("data-slug-mode", in: slugInput), "create")
      XCTAssertNil(attribute("data-slug-manual", in: slugInput))
    }

    // Verify AdminSlugGenerator normalizes multiline textarea and Markdown content cleanly.
    XCTAssertEqual(AdminSlugGenerator.slugify("# Hello World\nSecond line!"), "hello-world-second-line")
  }

  func testTagFieldStylesAdminTagsErrorAndLeavesRequiredSelectsToSelectHydration() throws {
    let requiredTags = FieldConfig(name: "keywords", label: "Keywords", fieldType: .tags, required: true)
    let sheets = HTMLGlobalStyle.collecting {
      _ = AdminFieldRenderer.render(requiredTags, value: "", multiValues: [], isCreate: true)
    }.currentStyleSheets()
    let css = sheets.map(\.css).joined(separator: "\n")
    XCTAssertTrue(css.contains(".admin-tags-error"))
    XCTAssertTrue(css.contains(".admin-tags-error-icon"))
    XCTAssertTrue(css.contains(".admin-tags-error-text"))
    XCTAssertTrue(css.contains("border-color: var(--border-color-red)") || css.contains("border-color:var(--border-color-red)"))

    let rendererURL = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()  // AdminCoreTests
      .deletingLastPathComponent()  // Tests
      .deletingLastPathComponent()  // admin-core
      .appendingPathComponent("Sources/AdminCore/Views/Pages/AdminFieldRenderer.swift")
    let source = try String(contentsOf: rendererURL, encoding: .utf8)
    XCTAssertFalse(source.contains("hydrateRequiredSelects"), "SelectHydration owns required SelectView validation")
    XCTAssertFalse(source.contains("admin-select-error"), "Duplicate unstyled .admin-select-error must not exist")
    XCTAssertTrue(source.contains(#"StatusIconView(.error, size: fontSizeMedium16).render()"#))
  }
}
