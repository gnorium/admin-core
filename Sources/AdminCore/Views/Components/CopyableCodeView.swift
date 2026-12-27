/// Pure copy-completion state resolver shared by `CopyableCodeHydration` and
/// unit tests (compiled for both `#if SERVER` and `#if CLIENT`).
internal enum CopyableCodeFeedback {
  static let copiedAriaLabel = "Copied"
  static let copiedAnnouncement = "Copied."
  static let selectedAnnouncement = "Could not copy automatically. Text selected to copy manually."
  static let failedAnnouncement = "Could not copy or select text."

  static func state(
    success: Bool,
    selectionSucceeded: Bool = false,
    defaultLabel: String
  ) -> (copied: Bool, ariaLabel: String, announcement: String, shouldSelectText: Bool) {
    if success {
      return (true, copiedAriaLabel, copiedAnnouncement, false)
    }
    return (
      false,
      defaultLabel,
      selectionSucceeded ? selectedAnnouncement : failedAnnouncement,
      true
    )
  }
}

#if SERVER
  import CSSBuilder
  import DesignTokens
  import DOMBuilder
  import HTMLBuilder
  import WebComponents
  import WebTypes

  /// Text to copy by hand into another app (an MFA secret, recovery codes):
  /// a CodeView in a bordered box, with a copy button that shows a check for
  /// two seconds once copying succeeds and announces the outcome politely.
  /// `CopyableCodeHydration` copies.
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
        span()
          .class("copyable-code-status")
          .role(.status)
          .ariaLive(.polite)
      }
      .class(`class`.isEmpty ? "copyable-code-view" : "copyable-code-view \(`class`)")
      .style {
        selector("&") {
          position(.relative)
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
        descendant(".copyable-code-status") {
          position(.absolute)
          width(px(1))
          height(px(1))
          margin(px(-1))
          padding(0)
          overflow(.hidden)
          clip(rect(px(0), px(0), px(0), px(0)))
          whiteSpace(.nowrap)
          borderWidth(0)
        }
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
        let status = view.querySelector(".copyable-code-status")
        final class CopyState: @unchecked Sendable {
          var resetTimerID: Int32 = -1
          var generation: Int32 = 0
        }
        let state = CopyState()
        _ = button.addEventListener(.click) { (_: Event) in
          state.generation &+= 1
          let expectedGeneration = state.generation
          if state.resetTimerID >= 0 {
            window.clearTimeout(state.resetTimerID)
            state.resetTimerID = -1
          }
          if let status {
            status.textContent = ""
          }
          window.navigator.clipboard.writeText(from: code) { success in
            guard state.generation == expectedGeneration else { return }
            let selected = success ? false : window.selectElementContents(code)
            let feedback = CopyableCodeFeedback.state(
              success: success,
              selectionSucceeded: selected,
              defaultLabel: label
            )
            button.setAttribute(data("copied"), feedback.copied)
            button.setAttribute("aria-label", feedback.ariaLabel)
            if let status {
              status.textContent = feedback.announcement
            }
            if feedback.copied {
              state.resetTimerID = window.setTimeout(2000) {
                guard state.generation == expectedGeneration else { return }
                state.resetTimerID = -1
                button.setAttribute(data("copied"), false)
                button.setAttribute("aria-label", label)
                if let status {
                  status.textContent = ""
                }
              }
            }
          }
        }
      }
    }
  }
#endif
