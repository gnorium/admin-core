import DOMBuilder
import HTMLBuilder
import WebComponents
import XCTest
@testable import AdminCore

/// Wave 37 (`WP-37E`, Finding #13 [P2]):
/// Verifies `ManageMFAView` associates server-rendered code errors with
/// `aria-invalid="true"` and `aria-describedby` while preserving the field
/// description ID in both clean and error states.
final class Wave37ManageMFAValidationTests: XCTestCase {
  private func attribute(_ name: String, in element: DOM.Element) -> String? {
    element.attributes.first { $0.0 == name }?.1
  }

  private func hasClass(_ className: String, in element: DOM.Element) -> Bool {
    guard let classes = attribute("class", in: element) else { return false }
    return classes.split(whereSeparator: \.isWhitespace).contains(Substring(className))
  }

  private func descendants(of node: DOM.Node) -> [DOM.Element] {
    var found: [DOM.Element] = []
    if let element = node as? DOM.Element {
      found.append(element)
      for child in element.children {
        found.append(contentsOf: descendants(of: child))
      }
    } else if let fragment = node as? DOM.DocumentFragment {
      for child in fragment.children {
        found.append(contentsOf: descendants(of: child))
      }
    }
    return found
  }

  private func textContent(of node: DOM.Node) -> String {
    if let text = node as? DOM.Text { return text.content }
    if let element = node as? DOM.Element { return element.children.map(textContent(of:)).joined() }
    if let fragment = node as? DOM.DocumentFragment { return fragment.children.map(textContent(of:)).joined() }
    return ""
  }

  func testManageMFAViewCleanStateAssociatesDescriptionOnlyAndOmitsErrorTokens() throws {
    let root = ManageMFAView(remainingRecoveryCodes: 8, recoveryCodeCount: 10).build()
    let all = descendants(of: root)

    for controlID in ["manage-mfa-regenerate-code", "manage-mfa-code"] {
      let input = try XCTUnwrap(all.first { $0.tag == "input" && attribute("id", in: $0) == controlID })
      XCTAssertNil(attribute("aria-invalid", in: input))
      XCTAssertEqual(attribute("aria-describedby", in: input), "\(controlID)-description")

      let description = try XCTUnwrap(
        all.first { hasClass("label-description", in: $0) && attribute("id", in: $0) == "\(controlID)-description" })
      XCTAssertEqual(textContent(of: description), "The 6-digit code your authenticator app shows.")

      XCTAssertNil(all.first { attribute("id", in: $0) == "\(controlID)-validation-message" })
    }
  }

  func testManageMFAViewRegenerateErrorLinksDescriptionAndValidationMessage() throws {
    let root = ManageMFAView(
      remainingRecoveryCodes: 4,
      recoveryCodeCount: 10,
      regenerateError: "That code didn't match."
    ).build()
    let all = descendants(of: root)

    let regenerateInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("id", in: $0) == "manage-mfa-regenerate-code" })
    XCTAssertEqual(attribute("aria-invalid", in: regenerateInput), "true")
    XCTAssertEqual(
      attribute("aria-describedby", in: regenerateInput),
      "manage-mfa-regenerate-code-description manage-mfa-regenerate-code-validation-message")

    let errorEl = try XCTUnwrap(
      all.first {
        hasClass("field-validation-message-view", in: $0)
          && attribute("id", in: $0) == "manage-mfa-regenerate-code-validation-message"
      })
    XCTAssertEqual(attribute("data-status", in: errorEl), "error")
    XCTAssertEqual(attribute("role", in: errorEl), "alert")
    XCTAssertTrue(textContent(of: errorEl).contains("That code didn't match."))

    // The sibling Turn Off MFA form remains unmarked.
    let disableInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("id", in: $0) == "manage-mfa-code" })
    XCTAssertNil(attribute("aria-invalid", in: disableInput))
    XCTAssertEqual(attribute("aria-describedby", in: disableInput), "manage-mfa-code-description")
    XCTAssertNil(all.first { attribute("id", in: $0) == "manage-mfa-code-validation-message" })
  }

  func testManageMFAViewDisableErrorLinksDescriptionAndValidationMessage() throws {
    let root = ManageMFAView(
      remainingRecoveryCodes: 2,
      recoveryCodeCount: 10,
      disableError: "Invalid authenticator code."
    ).build()
    let all = descendants(of: root)

    let disableInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("id", in: $0) == "manage-mfa-code" })
    XCTAssertEqual(attribute("aria-invalid", in: disableInput), "true")
    XCTAssertEqual(
      attribute("aria-describedby", in: disableInput),
      "manage-mfa-code-description manage-mfa-code-validation-message")

    let errorEl = try XCTUnwrap(
      all.first {
        hasClass("field-validation-message-view", in: $0)
          && attribute("id", in: $0) == "manage-mfa-code-validation-message"
      })
    XCTAssertEqual(attribute("data-status", in: errorEl), "error")
    XCTAssertEqual(attribute("role", in: errorEl), "alert")
    XCTAssertTrue(textContent(of: errorEl).contains("Invalid authenticator code."))

    // The sibling Regenerate Recovery Codes form remains unmarked.
    let regenerateInput = try XCTUnwrap(
      all.first { $0.tag == "input" && attribute("id", in: $0) == "manage-mfa-regenerate-code" })
    XCTAssertNil(attribute("aria-invalid", in: regenerateInput))
    XCTAssertEqual(
      attribute("aria-describedby", in: regenerateInput),
      "manage-mfa-regenerate-code-description")
    XCTAssertNil(all.first { attribute("id", in: $0) == "manage-mfa-regenerate-code-validation-message" })
  }
}
