#if SERVER
  import CSSBuilder
  import DesignTokens
  import DOMBuilder
  import HTMLBuilder
  import WebComponents
  import WebTypes

  private var baseRoute: String { Configuration.shared.baseRoute }

  /// List view for a registered model: selectable rows and bulk edit/delete/add actions.
  ///
  /// Backed by `TableView` with multi-select; pair with `IndexHydration` on the WASM client.
  public struct IndexView: HTMLContent {
    let admin: AnyModelAdmin
    let rows: [ListRow]

    /// - Parameters:
    ///   - admin: Type-erased model admin (columns and labels).
    ///   - rows: Rows to display.
    public init(admin: AnyModelAdmin, rows: [ListRow]) {
      self.admin = admin
      self.rows = rows
    }

    public func build() -> DOM.Node {
      let config = Configuration.shared
      let addURL = config.route("\(admin.urlPath)/new")
      let dashboardBase = config.dashboardRoute

      return TableView(
        captionContent: admin.modelNamePlural.isEmpty ? admin.modelName : admin.modelNamePlural,
        hideCaption: true,
        columns: admin.listFields.map { field in
          TableView.Column(
            id: field,
            label: admin.listHeaders[field] ?? field.capitalized,
            sortable: true
          )
        },
        data: rows.map { row in
          TableView.Row(
            id: row.id,
            cells: row.values
          )
        },
        selectionMode: TableView.SelectionMode.multiple,
        class: "index-view"
      ) {
        // Custom header with title and action buttons
        div {
          ButtonGroupView(
            buttons: [
              .init(
                value: "edit", label: "Edit",
                icon: IconView(
                  icon: { s in PencilIconView(size: s) }, size: ButtonView.ButtonSize.large.labelIconSize
                ).build(),
                disabled: true, size: .large, class: "bulk-edit-btn"),
              .init(
                value: "delete", label: "Delete",
                icon: IconView(
                  icon: { s in Trash2IconView(size: s) }, size: ButtonView.ButtonSize.large.labelIconSize
                ).build(),
                disabled: true, size: .large, class: "bulk-delete-btn"),
              .init(
                value: "add", label: "Add \(admin.modelName)",
                disabled: addURL.isEmpty,
                url: addURL.isEmpty ? nil : addURL,
                buttonColor: .blue, weight: .solid, size: .large
              ),
            ],
            class: "index-actions",
            data: ["base-route": dashboardBase, "url-path": admin.urlPath]
          )
        }
        .class("index-header")
        .style {
          selector("&") {
            display(.flex)
            justifyContent(.flexEnd)
            alignItems(.center)
            width(perc(100))
          }
          // The actions group: the header's own full-width, end-aligned row
          // (a button group takes no style of its own).
          descendant(".index-actions") {
            width(perc(100))
            justifyContent(.flexEnd)
          }
        }
      } thead: {
        // Use default thead from TableView
      } tbody: {
        // Use default tbody from TableView
      } tfoot: {
      } footer: {
      } emptyState: {
        div {
          div { "No \(admin.modelNamePlural.lowercased()) found" }
            .class("index-empty-title")
          div { "Click 'Add \(admin.modelName)' above to create one." }
            .class("index-empty-description")
        }
        .class("index-empty-state")
        .style {
          selector(".index-empty-title") {
            fontSize(fontSizeLarge18)
            fontWeight(fontWeightSemiBold)
          }
          selector(".index-empty-description") {
            color(colorSubtle)
          }
        }
      }
      .build()

    }
  }
#endif

#if CLIENT
  import DOMBuilder
  import EmbeddedSwiftUtilities
  import HTMLBuilder
  import WebAPIs
  import WebTypes

  /// Client hydration for ``IndexView``: enables bulk actions from table selection.
  public class IndexHydration: @unchecked Sendable {
    public static nonisolated(unsafe) var instance: IndexHydration?

    public static func hydrateIfPresent() {
      guard document.querySelector(".index-view") != nil else { return }
      instance = IndexHydration()
    }

    private var rootEl: DOM.Element?
    private var editBtn: DOM.Element?
    private var deleteBtn: DOM.Element?
    private var baseRoute: String = ""
    private var urlPath: String = ""
    private var deleting: Bool = false

    public init() {
      hydrate()
    }

    public func hydrate() {
      guard let indexRoot = document.querySelector(".index-view"),
        !stringEquals(indexRoot.getAttribute(data("index-hydrated")) ?? "", "true")
      else { return }
      indexRoot.setAttribute(data("index-hydrated"), "true")
      rootEl = indexRoot
      _ = window.addEventListener("pageshow") { [self] _ in
        self.deleting = false
        self.updateButtonStates()
      }

      // Read baseRoute and urlPath from server-rendered data attributes on .index-actions
      if let actions = indexRoot.querySelector(".index-actions") {
        baseRoute = actions.getAttribute(data("base-route")) ?? ""
        urlPath = actions.getAttribute(data("url-path")) ?? ""
      }

      editBtn = indexRoot.querySelector(".bulk-edit-btn")
      deleteBtn = indexRoot.querySelector(".bulk-delete-btn")

      // Listen for selection changes from the TableView (dispatched as CustomEvent)
      _ = indexRoot.addEventListener("table-selection-change") { (event: Event) in
        self.updateButtonStates()
      }

      _ = editBtn?.addEventListener(.click) { (event: Event) in
        self.handleBulkEdit()
      }

      _ = deleteBtn?.addEventListener(.click) { (event: Event) in
        self.handleBulkDelete()
      }
    }

    private func updateButtonStates() {
      let hasBase = !stringIsEmpty(baseRoute) && !stringIsEmpty(urlPath)
      let selectedCount = getSelectedIDs().count
      let hasSelection = selectedCount > 0 && hasBase
      let singleSelection = selectedCount == 1 && hasBase

      if let btn = editBtn {
        Self.setDisabled(btn, deleting || !singleSelection)
      }
      if let btn = deleteBtn {
        Self.setDisabled(btn, deleting || !hasSelection)
      }
    }

    private static func setDisabled(_ button: DOM.Element, _ disabled: Bool) {
      if disabled {
        _ = button.setAttribute("disabled", "disabled")
        _ = button.setAttribute("aria-disabled", "true")
      } else {
        button.removeAttribute("disabled")
        button.removeAttribute("aria-disabled")
      }
    }

    private func getSelectedIDs() -> [String] {
      getSelectedTargets().map { $0.id }
    }

    private func getSelectedTargets() -> [(id: String, rowVersion: String)] {
      guard let rootEl else { return [] }
      let checkboxes = rootEl.querySelectorAll("input[name='row-selection']")
      return checkboxes.compactMap { checkbox in
        guard let input = checkbox as? HTML.HTMLInputElement, input.checked, !stringIsEmpty(input.value) else {
          return nil
        }
        let rowVersion = input.closest("tr")?.getAttribute(data("row-version")) ?? ""
        return (id: input.value, rowVersion: rowVersion)
      }
    }

    private func handleBulkEdit() {
      let ids = getSelectedIDs()
      guard !deleting, ids.count == 1, let firstID = ids.first,
        !stringIsEmpty(baseRoute), !stringIsEmpty(urlPath)
      else { return }
      window.location.href = stringJoin(
        [
          baseRoute,
          "/",
          AdminPathEncoding.segment(urlPath),
          "/",
          AdminPathEncoding.segment(firstID),
          "/edit",
        ],
        separator: ""
      )
    }

    private func handleBulkDelete() {
      guard !deleting else { return }
      let targets = getSelectedTargets()
      guard !targets.isEmpty, !stringIsEmpty(baseRoute), !stringIsEmpty(urlPath) else { return }
      let ids = targets.map { $0.id }

      let count = targets.count
      let message =
        count == 1
        ? "Are you sure you want to delete this item?"
        : stringJoin(["Are you sure you want to delete ", intToString(count), " items?"], separator: "")

      let confirmed = window.confirm(message)
      if confirmed {
        deleting = true
        updateButtonStates()
        // A POST, never a link: a GET that deletes can be triggered from
        // another site, which the sign-in cookie (SameSite=Lax) follows.
        let listURL = stringJoin([baseRoute, "/", AdminPathEncoding.segment(urlPath)], separator: "")
        let options = RequestInit(
          method: "POST",
          headers: [
            ("Accept", "application/json"),
            ("X-Requested-With", "fetch"),
            ("Content-Type", "application/json"),
          ],
          body: .text(AdminDeletePayload.encodeTargets(targets))
        )
        window.fetch(stringJoin([listURL, "/delete"], separator: ""), options) { [self] response in
          if AdminFetchResponseCheck.isDeleteRowsSuccess(
            status: response.status,
            body: response.text,
            requestedIDs: ids
          ) {
            window.location.href = listURL
          } else {
            self.deleting = false
            self.updateButtonStates()
            if response.status == 401 || response.status == 403 {
              window.alert(
                stringJoin(
                  ["Authentication or MFA verification is required to delete items (HTTP ", intToString(response.status), ")."],
                  separator: ""
                )
              )
            } else if response.status >= 200 && response.status < 300 {
              window.alert("Could not delete items: unexpected server response (re-authenticate and try again).")
            } else {
              window.alert(
                stringJoin(["Could not delete items (HTTP ", intToString(response.status), ")."], separator: "")
              )
            }
          }
        }
      }
    }
  }
#endif
