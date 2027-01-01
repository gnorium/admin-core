import EmbeddedSwiftUtilities

/// Pure WASM-safe control snapshot formatting shared by `TableRowEditorHydration`
/// and host unit tests.
internal enum TableRowEditorSnapshot {
  static func encodeMultiSelect(name: String, selectedValues: [String]) -> String {
    var encodedValues: [String] = []
    encodedValues.reserveCapacity(selectedValues.count)
    for value in selectedValues {
      encodedValues.append(stringJoin([intToString(value.utf8.count), ":", value], separator: ""))
    }
    let joined = stringJoin(encodedValues, separator: ",")
    return stringJoin(
      ["M:", intToString(name.utf8.count), ":", name, "=", intToString(selectedValues.count), ":", joined],
      separator: ""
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

  /// Edit form for an existing database table row.
  public struct TableRowEditorView: HTMLContent {
    let tableName: String
    let data: FormData
    let columns: [String]
    let nullColumns: Set<String>
    let nullableColumns: Set<String>
    let rowVersion: String
    let admin: AnyModelAdmin?
    let config: TableBrowserConfig

    /// - Parameters:
    ///   - tableName: Database table name (display and form routing).
    ///   - data: Current field values (must include id when editing).
    ///   - columns: Column names when not using a ``ModelAdmin``.
    ///   - nullColumns: Columns whose current database value is SQL `NULL`.
    ///   - nullableColumns: Columns permitted to be explicitly cleared to SQL `NULL`.
    ///   - rowVersion: Canonical row revision token checked on submit for optimistic concurrency.
    ///   - admin: Optional model admin for richer field configs.
    ///   - config: Browser URLs and primary key settings.
    public init(
      tableName: String,
      data: FormData,
      columns: [String] = [],
      nullColumns: Set<String> = [],
      nullableColumns: Set<String> = [],
      rowVersion: String = "",
      admin: AnyModelAdmin? = nil,
      config: TableBrowserConfig = TableBrowserConfig()
    ) {
      self.tableName = tableName
      self.data = data
      self.columns = columns
      self.nullColumns = nullColumns
      self.nullableColumns = nullableColumns
      self.rowVersion = rowVersion
      self.admin = admin
      self.config = config
    }

    /// Builds an editor from a flat column → value map.
    public init(
      tableName: String,
      columns: [String],
      rowData: [String: String],
      rowID: String,
      nullColumns: Set<String> = [],
      nullableColumns: Set<String> = [],
      rowVersion: String = "",
      config: TableBrowserConfig = TableBrowserConfig()
    ) {
      self.tableName = tableName
      self.data = FormData(id: rowID, values: rowData)
      self.columns = columns
      self.nullColumns = nullColumns
      self.nullableColumns = nullableColumns
      self.rowVersion = rowVersion
      self.admin = nil
      self.config = config
    }

    public func build() -> DOM.Node {
      let rowID = data.id ?? ""
      let canSubmit =
        !config.primaryKeyMasked && !config.baseURL.isEmpty && !tableName.isEmpty && !rowID.isEmpty
      let displayRowID = (config.primaryKeyMasked || rowID.isEmpty) ? "—" : rowID
      let subtitleText =
        tableName.isEmpty
        ? "Editing row \(displayRowID)"
        : "Editing row \(displayRowID) in \(tableName)"

      return section {
        // Header
        header {
          h1 { "Edit Row" }
            .class("table-editor-title")

          p { subtitleText }
            .class("table-editor-subtitle")
        }
        .class("table-editor-header")

        // Edit form (omitted when table route or row identifier is unavailable)
        if canSubmit {
          form {
            let primaryKeyColumns: Set<String> =
              config.primaryKey.isEmpty ? [] : [config.primaryKey]
            let systemFields = Set([
              "submission_schema_version", "content_hash", "created_at", "updated_at",
            ])
            let editableColumns = columns.filter { !systemFields.contains($0) }

            // Disjoint metadata namespace: always emitted, never
            // suppressed by SQL columns named `_id`, `_row_version`, or `_null_*`.
            input()
              .type(.hidden)
              .name(AdminRowEditForm.metaID)
              .value(rowID)

            input()
              .type(.hidden)
              .name(AdminRowEditForm.metaRowVersion)
              .value(rowVersion)

            input()
              .type(.hidden)
              .name(AdminRowEditForm.metaChanged)
              .value("")
              .class("table-editor-changed-fields")

            // Fields
            if let admin = admin {
              for field in admin.editFields {
                let seg = AdminPathEncoding.segment(field.name)
                let effectiveField =
                  primaryKeyColumns.contains(field.name) && !field.readOnly
                  ? FieldConfig(
                    name: field.name,
                    label: field.label,
                    fieldType: field.fieldType,
                    required: field.required,
                    helpText: field.helpText,
                    placeholder: field.placeholder,
                    options: field.options,
                    slugSource: field.slugSource,
                    defaultValue: field.defaultValue,
                    readOnly: true
                  )
                  : field
                div {
                  AdminFieldRenderer.render(
                    effectiveField,
                    value: data.values[field.name] ?? field.defaultValue ?? "",
                    multiValues: data.multiValues[field.name] ?? [],
                    isCreate: false,
                    nameOverride: AdminRowEditForm.columnKey(field.name)
                  )
                }
                .class("table-editor-field-block")
                .data("column-seg", seg)
                .data("initial-null", "false")
              }
            } else {
              // Raw mode — every column encodes under `__gnorium_col[<seg>]` and
              // every NULL checkbox under `__gnorium_null[<seg>]`.
              for column in editableColumns {
                let seg = AdminPathEncoding.segment(column)
                let isPrimaryKey = primaryKeyColumns.contains(column)
                let isNull = nullColumns.contains(column)
                let value = isNull ? "" : (data.values[column] ?? "")
                let showsNullToggle = nullableColumns.contains(column) && !isPrimaryKey
                div {
                  Self.renderRawFieldGroup(
                    labelText: column,
                    fieldID: "field-col-\(seg)",
                    name: AdminRowEditForm.columnKey(column),
                    value: value,
                    readOnly: isPrimaryKey
                  )
                  if showsNullToggle {
                    CheckboxView(
                      id: "field-null-\(seg)",
                      name: AdminRowEditForm.nullKey(column),
                      value: "1",
                      checked: isNull,
                      class: "table-editor-null-toggle"
                    ) {
                      span {
                        span { "Set " }
                        span { "\(column) to " }
                          .class("table-editor-null-column")
                        span { "NULL" }
                      }
                    }
                  }
                }
                .class("table-editor-field-block")
                .data("column-seg", seg)
                .data("initial-null", isNull ? "true" : "false")
              }
            }

            // Action buttons
            ButtonGroupView(
              buttons: [
                .init(
                  value: "save", label: "Save Changes",
                  buttonColor: .blue, weight: .solid, size: .large, type: .submit, class: "btn-save"
                ),
                .init(
                  value: "cancel", label: "Cancel",
                  icon: IconView(icon: { s in XIconView(size: s) }, size: ButtonView.ButtonSize.large.labelIconSize).build(),
                  url: config.backURL.isEmpty ? nil : config.backURL, size: .large, class: "btn-cancel"
                ),
              ],
              class: "form-actions"
            )
          }
          .action(AdminPathEncoding.join(config.baseURL, [AdminPathEncoding.segment(tableName), AdminPathEncoding.segment(rowID)]))
          .method(.post)
          .class("table-editor-form")
        } else {
          AlertView(color: .orange, allowUserDismiss: false) {
            "This row cannot be edited because the table route or row identifier is unavailable."
          }
          if !config.backURL.isEmpty {
            ButtonGroupView(
              buttons: [
                .init(
                  value: "cancel", label: config.backLabel,
                  icon: IconView(icon: { s in ChevronLeftIconView(size: s) }, size: ButtonView.ButtonSize.large.labelIconSize).build(),
                  url: config.backURL, size: .large, class: "btn-cancel"
                )
              ],
              class: "form-actions"
            )
          }
        }
      }
      .class("table-row-editor-view")
      .style {
        selector("&") {
          display(.flex)
          flexDirection(.column)
          gap(spacing24)
          maxWidth(px(1000))
          marginInline(.auto)
        }
        descendant(".table-editor-header") {
          display(.flex)
          flexDirection(.column)
          gap(spacing8)
          paddingBlockEnd(spacing24)
          borderBlockEnd(borderWidthBase, .solid, borderColorSubtle)
        }
        descendant(".table-editor-title") {
          fontFamily(typographyFontSans)
          fontSize(fontSizeXXLarge24)
          fontWeight(fontWeightSemiBold)
          color(colorBase)
          margin(0)
        }
        descendant(".table-editor-subtitle") {
          fontFamily(typographyFontMono)
          fontSize(fontSizeMedium16)
          color(colorSubtle)
          margin(0)
        }
        descendant(".table-editor-form") {
          display(.flex)
          flexDirection(.column)
          gap(spacing24)
        }
        descendant(".table-editor-field-block") {
          display(.flex)
          flexDirection(.column)
          gap(spacing8)
        }
        descendant(".table-editor-null-toggle") {
          alignSelf(.flexStart)
        }
        descendant(".table-editor-null-column") {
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
        descendant(".form-actions") {
          width(perc(100))
          gap(spacing16)
          paddingBlockStart(spacing24)
          borderBlockStart(borderWidthBase, .solid, borderColorSubtle)
        }
      }
    }

    /// Whether a raw-mode table column should render in a `TextAreaView`:
    /// values that are long, contain line breaks (which `<input type="text">`
    /// silently strips), look like JSON, or belong to long-text columns.
    internal static func usesTextArea(column name: String, value: String) -> Bool {
      value.count > 100
        || value.utf8.contains(0x0A)
        || value.utf8.contains(0x0D)
        || name == "content"
        || name == "description"
        || value.hasPrefix("[")
        || value.hasPrefix("{")
    }

    /// One column's field shared by ``TableRowEditorView`` and
    /// ``TableRowCreatorView``: its name as the label (and the placeholder); a
    /// long, multiline, or JSON value in a text area.
    @HTMLBuilder
    internal static func renderRawFieldGroup(
      labelText: String,
      fieldID: String? = nil,
      name: String,
      value: String,
      readOnly: Bool = false,
      required: Bool = false
    ) -> [DOM.Node] {
      let resolvedID = fieldID ?? "field-\(name)"
      let isLongText = value.count > 100 || labelText == "content" || labelText == "description"
      let isJSON = value.hasPrefix("[") || value.hasPrefix("{")
      FieldView(id: resolvedID, optional: !required) {
        labelText
      } input: {
        if usesTextArea(column: labelText, value: value) {
          TextAreaView(
            id: resolvedID,
            name: name,
            placeholder: labelText,
            value: value,
            readonly: readOnly,
            required: required,
            rows: isJSON ? 8 : (isLongText ? 12 : 4),
            autosize: true
          )
        } else {
          TextInputView(
            id: resolvedID,
            name: name,
            placeholder: labelText,
            value: value,
            readonly: readOnly,
            required: required
          )
        }
      }
    }
  }
#endif

#if CLIENT
  import DOMBuilder
  import HTMLBuilder
  import WebAPIs
  import WebTypes

  /// Client hydration for ``TableRowEditorView``: tracks dirty column segments
  /// by exact UTF-8 bytes and writes `__gnorium_meta[changed]` so untouched
  /// multiline `\n` values are never rewritten to `\r\n` on save.
  public class TableRowEditorHydration: @unchecked Sendable {
    public static nonisolated(unsafe) var instance: TableRowEditorHydration?
    private static nonisolated(unsafe) var activeInstances: [TableRowEditorInstance] = []
    private static nonisolated(unsafe) var pageshowBound = false

    public static func hydrateIfPresent() {
      guard document.querySelector(".table-row-editor-view") != nil else { return }
      if let instance {
        instance.hydrate()
      } else {
        instance = TableRowEditorHydration()
      }
    }

    private final class TableRowEditorInstance: @unchecked Sendable {
      let root: DOM.Element
      let form: DOM.Element
      let changedInput: HTML.HTMLInputElement
      let baselines: [FieldBaseline]

      init(root: DOM.Element, form: DOM.Element, changedInput: HTML.HTMLInputElement) {
        self.root = root
        self.form = form
        self.changedInput = changedInput

        AdminFieldHydration.syncCheckboxHiddenInputs(in: form)

        let blocks = form.querySelectorAll(".table-editor-field-block")
        var captured: [FieldBaseline] = []
        for block in blocks {
          let seg = block.getAttribute(data("column-seg")) ?? ""
          guard !stringIsEmpty(seg) else { continue }
          captured.append(FieldBaseline(seg: seg, block: block, snapshot: TableRowEditorHydration.snapshot(of: block)))
        }
        self.baselines = captured

        _ = form.addEventListener(.input) { [self] _ in
          self.updateChanged()
        }
        _ = form.addEventListener(.change) { [self] _ in
          AdminFieldHydration.syncCheckboxHiddenInputs(in: self.form)
          self.updateChanged()
        }
        _ = form.addEventListener("select-change") { [self] _ in
          self.updateChanged()
        }
        for selectView in form.querySelectorAll(".select-view") {
          _ = selectView.addEventListener("select-change") { [self] _ in
            self.updateChanged()
          }
        }
        _ = form.addEventListener(.submit) { [self] (event: Event) in
          AdminFieldHydration.syncCheckboxHiddenInputs(in: self.form)
          _ = AdminFieldHydration.commitAndValidateTagFields(in: self.form, event: event)
          self.updateChanged()
        }
      }

      func handlePageshow() {
        AdminFieldHydration.syncCheckboxHiddenInputs(in: form)
        updateChanged()
      }

      func updateChanged() {
        var dirty: [String] = []
        for entry in baselines {
          let current = TableRowEditorHydration.snapshot(of: entry.block)
          if !AdminRowEditForm.utf8Equal(current, entry.snapshot) {
            dirty.append(entry.seg)
          }
        }
        changedInput.value = stringJoin(dirty, separator: ",")
      }
    }

    private struct FieldBaseline {
      let seg: String
      let block: DOM.Element
      let snapshot: String
    }

    public init() {
      hydrate()
    }

    private func hydrate() {
      Self.pruneDisconnected()
      Self.bindPageshowIfNeeded()
      for root in document.querySelectorAll(".table-row-editor-view") {
        guard !stringEquals(root.getAttribute(data("table-editor-hydrated")) ?? "", "true"),
          let form = root.querySelector(".table-editor-form"),
          let changedInput = form.querySelector(".table-editor-changed-fields") as? HTML.HTMLInputElement
        else { continue }
        root.setAttribute(data("table-editor-hydrated"), "true")
        Self.activeInstances.append(TableRowEditorInstance(root: root, form: form, changedInput: changedInput))
      }
    }

    private static func pruneDisconnected() {
      activeInstances = activeInstances.filter { $0.root.isConnected }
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

    private static func snapshot(of block: DOM.Element) -> String {
      var parts: [String] = []
      for el in block.querySelectorAll("input, textarea, select") {
        guard let name = el.getAttribute("name"), !stringIsEmpty(name) else { continue }
        if el.classList.contains("admin-checkbox-unchecked-value") { continue }
        let type = stringLowercased(el.getAttribute("type") ?? "")
        if let input = el as? HTML.HTMLInputElement {
          if stringEquals(type, "checkbox") || stringEquals(type, "radio") {
            let flag = input.checked ? "1" : "0"
            parts.append(stringJoin(["C:", intToString(name.utf8.count), ":", name, "=", flag], separator: ""))
          } else {
            let val = input.value
            parts.append(
              stringJoin(["I:", intToString(name.utf8.count), ":", name, "=", intToString(val.utf8.count), ":", val], separator: "")
            )
          }
        } else if let textarea = el as? HTML.HTMLTextAreaElement {
          let val = textarea.value
          parts.append(
            stringJoin(["T:", intToString(name.utf8.count), ":", name, "=", intToString(val.utf8.count), ":", val], separator: "")
          )
        } else if let selectEl = el as? HTML.HTMLSelectElement {
          if selectEl.hasAttribute("multiple") {
            let selectedOptions = selectEl.querySelectorAll("option:checked")
            var values: [String] = []
            values.reserveCapacity(selectedOptions.count)
            for optionEl in selectedOptions {
              let optVal: String
              if let option = optionEl as? HTML.HTMLOptionElement {
                optVal = option.value
              } else {
                optVal = optionEl.getAttribute("value") ?? ""
              }
              values.append(optVal)
            }
            parts.append(TableRowEditorSnapshot.encodeMultiSelect(name: name, selectedValues: values))
          } else {
            let val = selectEl.value
            parts.append(
              stringJoin(["S:", intToString(name.utf8.count), ":", name, "=", intToString(val.utf8.count), ":", val], separator: "")
            )
          }
        }
      }
      return stringJoin(parts, separator: "\u{1E}")
    }
  }
#endif
