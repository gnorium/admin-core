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
      TableView(
        captionContent: "",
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
                url: "\(baseRoute)/\(admin.urlPath)/new",
                buttonColor: .blue, weight: .solid, size: .large
              ),
            ],
            class: "index-actions",
            data: ["base-route": baseRoute, "url-path": admin.urlPath]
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
          div { "Click 'Add \(admin.modelName)' above to create one" }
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
      .render()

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
      }

      // Read baseRoute and urlPath from server-rendered data attributes on .index-actions
      if let actions = indexRoot.querySelector(".index-actions") {
        baseRoute = actions.getAttribute(data("base-route")) ?? "/admin-console"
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
      let selectedCount = getSelectedIDs().count
      let hasSelection = selectedCount > 0
      let singleSelection = selectedCount == 1

      if let btn = editBtn {
        Self.setDisabled(btn, !singleSelection)
      }
      if let btn = deleteBtn {
        Self.setDisabled(btn, !hasSelection)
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
      guard let rootEl else { return [] }
      let checkboxes = rootEl.querySelectorAll("input[name='row-selection']")
      return checkboxes.compactMap { checkbox in
        guard let input = checkbox as? HTML.HTMLInputElement, input.checked, !stringIsEmpty(input.value) else {
          return nil
        }
        return input.value
      }
    }

    private func handleBulkEdit() {
      let ids = getSelectedIDs()
      guard ids.count == 1, let firstID = ids.first, !stringIsEmpty(urlPath) else { return }
      window.location.href = "\(baseRoute)/\(urlPath)/\(encodeURIComponent(firstID))/edit"
    }

    private func handleBulkDelete() {
      guard !deleting else { return }
      let ids = getSelectedIDs()
      guard !ids.isEmpty, !stringIsEmpty(urlPath) else { return }

      let count = ids.count
      let message =
        count == 1
        ? "Are you sure you want to delete this item?"
        : "Are you sure you want to delete \(count) items?"

      let confirmed = window.confirm(message)
      if confirmed {
        deleting = true
        let idsParam = encodeURIComponent(AdminDeletePayload.encode(ids))
        // A POST, never a link: a GET that deletes can be triggered from
        // another site, which the sign-in cookie (SameSite=Lax) follows.
        let listURL = "\(baseRoute)/\(urlPath)"
        let options = RequestInit(
          method: "POST",
          headers: [("Content-Type", "application/x-www-form-urlencoded")],
          body: .text("ids=\(idsParam)")
        )
        window.fetch("\(listURL)/delete", options) { [self] response in
          if response.ok {
            window.location.href = listURL
          } else {
            self.deleting = false
            window.alert("Could not delete items (HTTP \(response.status)).")
          }
        }
      }
    }
  }
#endif
