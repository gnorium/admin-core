#if SERVER
  import CSSBuilder
  import DesignTokens
  import DOMBuilder
  import Foundation
  import HTMLBuilder
  import WebComponents
  import WebTypes

  /// Top navigation bar for authenticated admin pages.
  ///
  /// Shows the site name, greeting with `username`, and a sign-out control.
  /// Named for its package so its stylesheet and root class never collide with
  /// a host app's `NavbarView`.
  public struct AdminCoreNavbarView: HTMLContent {
    let siteName: String
    let username: String
    let signOutUrl: String?

    /// Creates a navbar.
    /// - Parameters:
    ///   - siteName: Brand / product name in the bar.
    ///   - username: Display name of the signed-in user.
    ///   - signOutUrl: Sign-out endpoint; defaults to `Configuration.shared.route("sign-out")`.
    public init(
      siteName: String = "Admin Console",
      username: String,
      signOutUrl: String? = nil
    ) {
      self.siteName = siteName
      self.username = username
      let resolvedSignOut = (signOutUrl ?? Configuration.shared.route("sign-out"))
        .trimmingCharacters(in: .whitespacesAndNewlines)
      self.signOutUrl = resolvedSignOut.isEmpty ? nil : resolvedSignOut
    }

    public func build() -> DOM.Node {
      let dashboardRoute = Configuration.shared.dashboardRoute

      return div {
        nav {
          div {
            if !dashboardRoute.isEmpty {
              a { siteName }
                .href(dashboardRoute)
                .class("admin-core-navbar-brand")
            } else {
              span { siteName }
                .class("admin-core-navbar-brand")
            }
          }
          .class("admin-core-navbar-brand-wrapper")

          div {
            div {
              span { "Welcome, " }
                .class("admin-core-navbar-welcome")
              span { username }
                .class("admin-core-navbar-username")
            }
            .class("admin-core-navbar-user-details")

            // Ellipsis settings button: quiet, as every navbar's icon
            // buttons are (user, 2026-10-11).
            EllipsisMenuButtonView(weight: .quiet)
          }
          .class("admin-core-navbar-actions")
        }
        .class("admin-core-navbar-nav")
        .ariaLabel("Admin navigation")

        // Ellipsis overlay menu
        EllipsisMenuView {
          // Color Scheme
          div {
            span { "Color Scheme" }
              .class("ellipsis-section-header")

            // Every button in the menu is large (user, 2026-10-12).
            ColorSchemeButtonGroupView(size: .large)
          }
          .class("ellipsis-section")

          // Contrast
          div {
            span { "Contrast" }
              .class("ellipsis-section-header")

            ContrastButtonGroupView(size: .large)
          }
          .class("ellipsis-section")

          if let signOutUrl = signOutUrl {
            div {}
              .class("ellipsis-divider")

            div {
              // A form, never a link: signing out is a POST.
              form {
                ButtonView(
                  label: "Sign Out",
                  icon: IconView(icon: { s in LogOutIconView(size: s) }, size: ButtonView.ButtonSize.large.iconSize),
                  weight: .subtle,
                  size: .large,
                  type: .submit,
                  fullWidth: true,
                  labelFontWeight: fontWeightNormal,
                  contentJustifyContent: .flexStart
                )
              }
              .action(signOutUrl)
              .method(.post)
              .class("ellipsis-menu-link")
            }
            .class("ellipsis-section")
          }
        }
      }
      .class("admin-core-navbar-view")
      .style {
        selector("&") {
          display(.flex)
          flexDirection(.column)
        }
        selector(".admin-core-navbar-nav") {
          backgroundColor(backgroundColorBase)
          padding(spacing16)
          display(.flex)
          justifyContent(.spaceBetween)
          alignItems(.center)
          borderBottom(borderWidthBase, borderStyleBase, borderColorSubtle)
        }
        selector(".admin-core-navbar-brand-wrapper") {
          display(.flex)
          alignItems(.center)
        }
        selector(".admin-core-navbar-brand") {
          fontFamily(typographyFontSans)
          fontSize(fontSizeLarge18)
          fontWeight(fontWeightSemiBold)
          color(colorBase)
          textDecoration(.none)
          letterSpacing(px(0.5))
          textTransform(.uppercase)
        }
        selector(".admin-core-navbar-actions") {
          display(.flex)
          gap(spacing16)
          alignItems(.center)
        }
        selector(".admin-core-navbar-user-details") {
          display(.flex)
          alignItems(.center)
          gap(spacing4)
        }
        selector(".admin-core-navbar-welcome") {
          fontSize(fontSizeMedium16)
          color(colorSubtle)
        }
        selector(".admin-core-navbar-username") {
          fontSize(fontSizeMedium16)
          fontWeight(fontWeightSemiBold)
          color(colorBase)
        }
        selector(".ellipsis-section") {
          display(.flex)
          flexDirection(.column)
          gap(spacing8)
        }
        selector(".ellipsis-section-header") {
          fontFamily(typographyFontSans)
          fontSize(fontSizeMedium16)
          fontWeight(fontWeightSemiBold)
          color(colorSubtle)
          letterSpacing(px(0.5))
        }
        selector(".ellipsis-divider") {
          height(px(1))
          backgroundColor(borderColorSubtle)
        }
        selector(".ellipsis-menu-link") {
          textDecoration(.none)
          width(perc(100))
        }
      }
    }
  }
#endif
