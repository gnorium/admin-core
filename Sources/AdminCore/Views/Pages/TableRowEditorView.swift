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

      return section {
        // Header
        header {
          h1 { "Edit Row" }
            .class("table-editor-title")

          p { "Editing row \(rowID) in \(tableName)" }
            .class("table-editor-subtitle")
        }
        .class("table-editor-header")

        // Edit form
        form {
          let primaryKeyColumns: Set<String> =
            config.primaryKey.isEmpty ? [] : [config.primaryKey]
          let systemFields = Set([
            "submission_schema_version", "content_hash", "created_at", "updated_at",
          ])
          let editableColumns = columns.filter { !systemFields.contains($0) }

          // Disjoint metadata namespace (`Contract C6`): always emitted, never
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
                url: config.backURL, size: .large, class: "btn-cancel"
              ),
            ],
            class: "form-actions"
          )
        }
        .action("\(config.baseURL)/\(AdminPathEncoding.segment(tableName))/\(AdminPathEncoding.segment(rowID))")
        .method(.post)
        .class("table-editor-form")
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
        || value.contains("\n")
        || value.contains("\r")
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
  import EmbeddedSwiftUtilities
  import HTMLBuilder
  import WebAPIs
  import WebTypes

  /// Client hydration for ``TableRowEditorView``: tracks dirty column segments
  /// by exact UTF-8 bytes and writes `__gnorium_meta[changed]` so untouched
  /// multiline `\n` values are never rewritten to `\r\n` on save (`F178`).
  public class TableRowEditorHydration: @unchecked Sendable {
    public static nonisolated(unsafe) var instance: TableRowEditorHydration?

    public static func hydrateIfPresent() {
      guard document.querySelector(".table-row-editor-view") != nil else { return }
      instance = TableRowEditorHydration()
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
      for root in document.querySelectorAll(".table-row-editor-view") {
        guard !stringEquals(root.getAttribute(data("table-editor-hydrated")) ?? "", "true"),
          let form = root.querySelector(".table-editor-form")
        else { continue }
        root.setAttribute(data("table-editor-hydrated"), "true")

        guard let changedInput = form.querySelector(".table-editor-changed-fields") as? HTML.HTMLInputElement
        else { continue }

        let blocks = form.querySelectorAll(".table-editor-field-block")
        var baselines: [FieldBaseline] = []
        for block in blocks {
          let seg = block.getAttribute(data("column-seg")) ?? ""
          guard !stringIsEmpty(seg) else { continue }
          baselines.append(FieldBaseline(seg: seg, block: block, snapshot: Self.snapshot(of: block)))
        }

        let snapshotBaselines = baselines
        final class ChangedTracker: @unchecked Sendable {
          var eventDirtySegs: [String] = []
        }
        let tracker = ChangedTracker()

        let updateChanged: @Sendable () -> Void = {
          var dirty: [String] = []
          for entry in snapshotBaselines {
            let current = Self.snapshot(of: entry.block)
            let markedByEvent = tracker.eventDirtySegs.contains(where: { stringEquals($0, entry.seg) })
            if markedByEvent || !AdminRowEditForm.utf8Equal(current, entry.snapshot) {
              dirty.append(entry.seg)
            }
          }
          changedInput.value = stringJoin(dirty, separator: ",")
        }

        _ = form.addEventListener(.input) { _ in updateChanged() }
        _ = form.addEventListener(.change) { (event: Event) in
          if let target = event.target,
            stringEquals(stringLowercased(target.tagName), "select"),
            target.hasAttribute("multiple"),
            let block = target.closest(".table-editor-field-block"),
            let seg = block.getAttribute(data("column-seg")),
            !stringIsEmpty(seg),
            !tracker.eventDirtySegs.contains(where: { stringEquals($0, seg) })
          {
            tracker.eventDirtySegs.append(seg)
          }
          updateChanged()
        }
        _ = form.addEventListener("select-change") { _ in updateChanged() }
        _ = form.addEventListener(.submit) { _ in updateChanged() }
      }
    }

    private static func snapshot(of block: DOM.Element) -> String {
      var parts: [String] = []
      for el in block.querySelectorAll("input, textarea, select") {
        let type = stringLowercased(el.getAttribute("type") ?? "")
        if let input = el as? HTML.HTMLInputElement {
          if stringEquals(type, "checkbox") || stringEquals(type, "radio") {
            let flag = input.checked ? "1" : "0"
            let name = input.getAttribute("name") ?? ""
            parts.append(stringJoin(["C:", intToString(name.utf8.count), ":", name, "=", flag], separator: ""))
          } else {
            let val = input.value
            let name = input.getAttribute("name") ?? ""
            parts.append(
              stringJoin(["I:", intToString(name.utf8.count), ":", name, "=", intToString(val.utf8.count), ":", val], separator: "")
            )
          }
        } else if let textarea = el as? HTML.HTMLTextAreaElement {
          let val = textarea.value
          let name = textarea.getAttribute("name") ?? ""
          parts.append(
            stringJoin(["T:", intToString(name.utf8.count), ":", name, "=", intToString(val.utf8.count), ":", val], separator: "")
          )
        } else if let selectEl = el as? HTML.HTMLSelectElement {
          let val = selectEl.value
          let name = selectEl.getAttribute("name") ?? ""
          parts.append(
            stringJoin(["S:", intToString(name.utf8.count), ":", name, "=", intToString(val.utf8.count), ":", val], separator: "")
          )
        }
      }
      return stringJoin(parts, separator: "\u{1E}")
    }
  }
#endif
