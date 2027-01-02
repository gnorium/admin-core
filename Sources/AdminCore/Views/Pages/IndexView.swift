import EmbeddedSwiftUtilities

/// Pure WASM-safe operation-generation gate shared by async admin views
/// (`IndexView`, `TableRowDetailsView`, `UsersView`) so completed requests from
/// a detached, replaced, or bfcache-reset view never reconcile stale controls,
/// present stale errors, reload, or navigate away from a replacement view.
internal struct AdminOperationGate: Sendable {
  private(set) var generation: Int = 0

  init() {}

  mutating func begin() -> Int {
    generation &+= 1
    return generation
  }

  mutating func invalidate() {
    generation &+= 1
  }

  func isCurrent(_ token: Int, isConnected: Bool) -> Bool {
    isConnected && generation == token
  }
}

/// Pure WASM-safe delete confirmation prompt builder shared by `IndexHydration`
/// and host unit tests.
internal enum IndexDeletePrompt {
  static func title(selectedCount: Int) -> String {
    if selectedCount == 1 {
      return "Delete 1 item?"
    }
    return stringJoin(["Delete ", intToString(selectedCount), " items?"], separator: "")
  }

  static func note(selectedCount: Int) -> String {
    selectedCount == 1 ? "It can't be restored." : "They can't be restored."
  }
}

#if SERVER
  import CSSBuilder
  import DesignTokens
  import DOMBuilder
  import HTMLBuilder
  import WebComponents
  import WebTypes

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
      let addURL = config.route("\(AdminPathEncoding.segment(admin.urlPath))/new")
      let dashboardBase = config.dashboardRoute

      return section {
        div {
          AlertView(color: .red, allowUserDismiss: false, class: "index-error-alert") {
            span {}
              .class("index-error-text")
          }
        }
        .class("index-error")
        .addingBooleanAttribute("hidden", true)

        TableView(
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
          class: "index-table"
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

        DialogView(
          title: "Delete items?",
          primaryAction: .init(label: "Delete", color: .red),
          defaultAction: .cancel,
          class: "index-delete-dialog"
        ) {
          p { "They can't be restored." }
            .class("index-delete-note")
        }
      }
      .class("index-view")
      .style {
        selector("&") {
          display(.flex)
          flexDirection(.column)
          gap(spacing24)
        }
        descendant(".index-error[hidden]") { display(.none) }
        descendant(".index-delete-note") {
          margin(0)
          fontFamily(typographyFontSans)
          fontSize(fontSizeMedium16)
          lineHeight(lineHeightSmall22)
          color(colorBase)
        }
      }
    }
  }
#endif

#if CLIENT
  import DOMBuilder
  import HTMLBuilder
  import WebAPIs
  import WebComponents
  import WebTypes

  private final class IndexInstance: @unchecked Sendable {
    let root: DOM.Element
    private let tableEl: DOM.Element
    private var editBtn: DOM.Element?
    private var deleteBtn: DOM.Element?
    private var dialog: DOM.Element?
    private var errorContainer: DOM.Element?
    private var errorText: DOM.Element?
    private var baseRoute: String = ""
    private var urlPath: String = ""
    private var deleting: Bool = false
    private var operationGate = AdminOperationGate()

    init(root: DOM.Element) {
      self.root = root
      self.tableEl = root.querySelector(".index-table") ?? root

      // Read baseRoute and urlPath from server-rendered data attributes on .index-actions
      if let actions = root.querySelector(".index-actions") {
        baseRoute = AdminPathEncoding.normalizedBaseURL(actions.getAttribute(data("base-route")) ?? "")
        urlPath = actions.getAttribute(data("url-path")) ?? ""
      }

      editBtn = root.querySelector(".bulk-edit-btn")
      deleteBtn = root.querySelector(".bulk-delete-btn")
      dialog = root.querySelector(".index-delete-dialog")
      errorContainer = root.querySelector(".index-error")
      errorText = root.querySelector(".index-error-text")

      // Listen for selection changes from the TableView (dispatched as CustomEvent)
      _ = tableEl.addEventListener("table-selection-change") { [self] (_: Event) in
        self.updateButtonStates()
      }

      _ = editBtn?.addEventListener(.click) { [self] (_: Event) in
        self.handleBulkEdit()
      }

      if let deleteBtn, let dialog {
        let close: @Sendable () -> Void = { DialogView.close(dialog) }

        _ = deleteBtn.addEventListener(.click) { [self] (_: Event) in
          self.openDeleteDialog(opener: deleteBtn, dialog: dialog)
        }
        _ = dialog.addEventListener("dialog-default") { _ in
          close()
        }
        _ = dialog.addEventListener("dialog-primary") { [self] _ in
          self.confirmBulkDelete(dialog: dialog)
        }
      }

      updateButtonStates()
    }

    func invalidateOperations() {
      operationGate.invalidate()
    }

    func handlePageshow() {
      operationGate.invalidate()
      deleting = false
      clearError()
      updateButtonStates()
    }

    private func showError(_ message: String) {
      if let errorText {
        errorText.textContent = message
      }
      errorContainer?.removeAttribute("hidden")
    }

    private func clearError() {
      if let errorText {
        errorText.textContent = ""
      }
      _ = errorContainer?.setAttribute("hidden", "hidden")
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
      let checkboxes = root.querySelectorAll("input[name='row-selection']")
      return checkboxes.compactMap { checkbox in
        guard let input = checkbox as? HTML.HTMLInputElement, input.checked else {
          return nil
        }
        let row = input.closest("tr")
        if let row,
          stringEquals(row.getAttribute(data("row-actionable")) ?? "", "false")
        {
          return nil
        }
        let value = input.value
        guard AdminDeletePayload.isValidID(value) else { return nil }
        let rowVersion = row?.getAttribute(data("row-version")) ?? ""
        return (id: value, rowVersion: rowVersion)
      }
    }

    private func handleBulkEdit() {
      let ids = getSelectedIDs()
      guard !deleting, ids.count == 1, let firstID = ids.first,
        !stringIsEmpty(baseRoute), !stringIsEmpty(urlPath)
      else { return }
      window.location.href = AdminPathEncoding.join(
        baseRoute,
        [AdminPathEncoding.segment(urlPath), AdminPathEncoding.segment(firstID), "edit"]
      )
    }

    private func openDeleteDialog(opener: DOM.Element, dialog: DOM.Element) {
      guard !deleting else { return }
      let targets = getSelectedTargets()
      guard !targets.isEmpty, !stringIsEmpty(baseRoute), !stringIsEmpty(urlPath) else { return }
      clearError()
      let title = IndexDeletePrompt.title(selectedCount: targets.count)
      if let titleEl = dialog.querySelector(".dialog-header-title") {
        titleEl.textContent = title
      }
      _ = dialog.setAttribute("aria-label", title)
      if let noteEl = dialog.querySelector(".index-delete-note") {
        noteEl.textContent = IndexDeletePrompt.note(selectedCount: targets.count)
      }
      DialogView.showModal(dialog, opener: opener)
    }

    private func confirmBulkDelete(dialog: DOM.Element) {
      guard !deleting else {
        DialogView.close(dialog)
        return
      }
      let targets = getSelectedTargets()
      guard !targets.isEmpty, !stringIsEmpty(baseRoute), !stringIsEmpty(urlPath) else {
        DialogView.close(dialog)
        return
      }
      let ids = targets.map { $0.id }

      deleting = true
      let generation = operationGate.begin()
      updateButtonStates()
      DialogView.close(dialog)

      // A POST, never a link: a GET that deletes can be triggered from
      // another site, which the sign-in cookie (SameSite=Lax) follows.
      let listURL = AdminPathEncoding.join(baseRoute, [AdminPathEncoding.segment(urlPath)])
      let options = RequestInit(
        method: "POST",
        headers: [
          ("Accept", "application/json"),
          ("X-Requested-With", "fetch"),
          ("Content-Type", "application/json"),
        ],
        body: .text(AdminDeletePayload.encodeTargets(targets))
      )
      window.fetch(AdminPathEncoding.join(listURL, ["delete"]), options) { [self] response in
        guard self.operationGate.isCurrent(generation, isConnected: self.root.isConnected) else {
          return
        }
        if AdminFetchResponseCheck.isDeleteRowsSuccess(
          status: response.status,
          body: response.text,
          requestedIDs: ids,
          contentType: response.contentType,
          redirected: response.redirected
        ) {
          window.location.href = listURL
        } else {
          self.deleting = false
          self.updateButtonStates()
          self.showError(AdminFetchErrorMessage.itemsDelete(status: response.status))
        }
      }
    }
  }

  /// Client hydration for ``IndexView``: enables bulk actions from table selection.
  public class IndexHydration: @unchecked Sendable {
    public static nonisolated(unsafe) var instance: IndexHydration?
    private static nonisolated(unsafe) var activeInstances: [IndexInstance] = []
    private static nonisolated(unsafe) var pageshowBound = false

    public static func hydrateIfPresent() {
      guard document.querySelector(".index-view") != nil else { return }
      if let instance {
        instance.hydrate()
      } else {
        instance = IndexHydration()
      }
    }

    public init() {
      hydrate()
    }

    public func hydrate() {
      Self.pruneDisconnected()
      Self.bindPageshowIfNeeded()
      for indexRoot in document.querySelectorAll(".index-view") {
        guard !stringEquals(indexRoot.getAttribute(data("index-hydrated")) ?? "", "true") else { continue }
        indexRoot.setAttribute(data("index-hydrated"), "true")
        Self.activeInstances.append(IndexInstance(root: indexRoot))
      }
    }

    private static func pruneDisconnected() {
      var kept: [IndexInstance] = []
      for inst in activeInstances {
        if inst.root.isConnected {
          kept.append(inst)
        } else {
          inst.invalidateOperations()
        }
      }
      activeInstances = kept
    }

    private static func bindPageshowIfNeeded() {
      guard !pageshowBound else { return }
      pageshowBound = true
      _ = window.addEventListener("pageshow") { _ in
        Self.pruneDisconnected()
        for inst in Self.activeInstances {
          inst.handlePageshow()
        }
      }
    }
  }
#endif
