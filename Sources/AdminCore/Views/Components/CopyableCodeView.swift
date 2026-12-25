#if SERVER
  import CSSBuilder
  import DesignTokens
  import DOMBuilder
  import HTMLBuilder
  import WebComponents
  import WebTypes

  /// Text to copy by hand into another app (an MFA secret, recovery codes):
  /// a CodeView in a bordered box, with a copy button that shows a check for
  /// two seconds once it has copied. `CopyableCodeHydration` copies.
  public struct CopyableCodeView: HTMLContent {
    let text: String
    let copyLabel: String
    let `class`: String

    /// - Parameters:
    ///   - text: What is shown and copied; lines stay lines.
    ///   - copyLabel: The copy button's accessible name ("Copy secret").
    ///   - class: The page's own class for this box, beside the view's.
    public init(_ text: String, copyLabel: String, class: String = "") {
      self.text = text
      self.copyLabel = copyLabel
      self.class = `class`
    }

    public func build() -> DOM.Node {
      div {
        CodeView(text, language: "plaintext", showLineNumbers: false)
        ButtonView(
          weight: .plain, size: .medium, iconOnly: true, ariaLabel: copyLabel, class: "copyable-code-copy",
          data: [("copied", "false"), ("copy-label", copyLabel)]
        ) {
          span { CopyIconView(size: ButtonView.ButtonSize.medium.iconSize) }
            .class("copyable-code-copy-icon")
          span { CheckIconView(size: ButtonView.ButtonSize.medium.iconSize) }
            .class("copyable-code-copied-icon")
        }
      }
      .class(`class`.isEmpty ? "copyable-code-view" : "copyable-code-view \(`class`)")
      .style {
        selector("&") {
          display(.flex)
          alignItems(.center)
          justifyContent(.spaceBetween)
          gap(spacing8)
          // 8 on every side, round the code and its medium copy button.
          padding(spacing8)
          border(borderWidthBase, .solid, borderColorSubtle)
          borderRadius(borderRadiusBase)
        }
        descendant(".code-view") {
          minWidth(0)
          overflowX(.auto)
        }
        descendant(".copyable-code-copied-icon") { display(.none) }
        descendant(".copyable-code-copy[data-copied='true'] .copyable-code-copy-icon") { display(.none) }
        descendant(".copyable-code-copy[data-copied='true'] .copyable-code-copied-icon") { display(.flex) }
      }
    }
  }
#endif

#if CLIENT
  import DOMBuilder
  import EmbeddedSwiftUtilities
  import HTMLBuilder
  import WebAPIs
  import WebTypes

  /// Client hydration for every ``CopyableCodeView`` on the page.
  public class CopyableCodeHydration: @unchecked Sendable {
    public static nonisolated(unsafe) var instance: CopyableCodeHydration?

    public static func hydrateIfPresent() {
      guard document.querySelector(".copyable-code-view") != nil else { return }
      instance = CopyableCodeHydration()
    }

    public init() {
      for view in document.querySelectorAll(".copyable-code-view") {
        guard !stringEquals(view.getAttribute(data("copyable-code-hydrated")) ?? "", "true"),
          let button = view.querySelector(".copyable-code-copy"),
          let code = view.querySelector("code")
        else { continue }
        view.setAttribute(data("copyable-code-hydrated"), "true")
        let label = button.getAttribute(data("copy-label")) ?? "Copy"
        final class ResetTimer: @unchecked Sendable { var id: Int32 = -1 }
        let resetTimer = ResetTimer()
        _ = button.addEventListener(.click) { (event: Event) in
          window.navigator.clipboard.writeText(from: code)
          if resetTimer.id >= 0 {
            window.clearTimeout(resetTimer.id)
          }
          button.setAttribute(data("copied"), true)
          button.setAttribute("aria-label", "Copied")
          resetTimer.id = window.setTimeout(2000) {
            resetTimer.id = -1
            button.setAttribute(data("copied"), false)
            button.setAttribute("aria-label", label)
          }
        }
      }
    }
  }
#endif
