#if SERVER
  import CSSBuilder
  import DesignTokens
  import DOMBuilder
  import HTMLBuilder
  import WebComponents
  import WebTypes

  private var baseRoute: String { Configuration.shared.baseRoute }

  /// Invite-token registration form for creating an admin account.
  public struct RegisterView: HTMLContent {
    let token: String
    let errorMessage: String?

    /// - Parameters:
    ///   - token: Invite token submitted with the form.
    ///   - errorMessage: Optional error banner text.
    public init(token: String, errorMessage: String? = nil) {
      self.token = token
      self.errorMessage = errorMessage
    }

    public func build() -> DOM.Node {
      div {
        div {
          h1 { "Create Admin Account" }
            .class("register-title")

          div {
            if let error = errorMessage {
              div { error }
                .class("register-error")
            }

            form {
              div {
                FieldView(id: "username") {
                  "Username"
                } input: {
                  TextInputView(
                    id: "username", name: "username", placeholder: "Username", required: true)
                }

                FieldView(id: "email") {
                  "Email address"
                } input: {
                  TextInputView(
                    id: "email", name: "email", placeholder: "Email address", type: .email,
                    required: true)
                }

                FieldView(id: "password") {
                  "Password"
                } input: {
                  TextInputView(
                    id: "password", name: "password", placeholder: "Password",
                    type: .password, required: true,
                    inputAttributes: [("aria-describedby", "password-help-text")])
                } helpText: {
                  "Choose a strong password."
                }
              }
              .class("register-fields")

              ButtonView(
                label: "Complete Registration", icon: IconView(icon: { s in UserPlusIconView(size: s) }, size: ButtonView.ButtonSize.large.labelIconSize), buttonColor: .blue, weight: .solid, size: .large, type: .submit,
                fullWidth: true)
            }
            .class("admin-register-form")
            .action("\(baseRoute)/register/\(AdminPathEncoding.segment(token))")
            .method(.post)
          }
          .class("register-body")
        }
        .class("register-card")
      }
      .class("register-view")
      .style {
        selector("&") {
          display(.flex)
          justifyContent(.center)
          alignItems(.center)
          backgroundColor(backgroundColorNeutralSubtle)
          fontFamily(typographyFontSans)
        }
        descendant(".register-card") {
          display(.flex)
          flexDirection(.column)
          gap(spacing32)
          width(perc(100))
          maxWidth(px(480))
          padding(spacing48)
          backgroundColor(backgroundColorBase)
          border(borderWidthBase, .solid, borderColorSubtle)
          borderRadius(borderRadiusBase)
        }
        descendant(".register-title") {
          fontSize(fontSizeXXLarge24)
          margin(0)
          textAlign(.center)
          fontFamily(typographyFontSans)
          fontWeight(fontWeightSemiBold)
          color(colorBase)
        }
        descendant(".register-body") {
          display(.flex)
          flexDirection(.column)
          gap(spacing24)
        }
        descendant(".register-error") {
          color(colorRed)
          backgroundColor(backgroundColorRedSubtle)
          padding(spacing16)
          borderRadius(borderRadiusBase)
          textAlign(.center)
          fontSize(fontSizeMedium16)
          fontWeight(fontWeightNormal)
        }
        descendant(".admin-register-form") {
          display(.flex)
          flexDirection(.column)
          gap(spacing32)
        }
        descendant(".register-fields") {
          display(.flex)
          flexDirection(.column)
          gap(spacing24)
        }
      }

    }
  }
#endif
