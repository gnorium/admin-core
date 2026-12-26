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
            config.primaryKey.isEmpty ? ["_id"] : ["_id", config.primaryKey]
          let systemFields = Set([
            "submission_schema_version", "content_hash", "created_at", "updated_at",
          ])
          let editableColumns = columns.filter { !systemFields.contains($0) }

          // Hidden field for row ID (omitted only if raw mode already renders a
          // read-only `_id` column so `_id` is never duplicated in form data).
          if admin != nil || !editableColumns.contains("_id") {
            input()
              .type(.hidden)
              .name("_id")
              .value(rowID)
          }

          // Canonical row revision token verified server-side under SELECT ... FOR UPDATE.
          if admin != nil || !editableColumns.contains("_row_version") {
            input()
              .type(.hidden)
              .name("_row_version")
              .value(rowVersion)
          }

          // Fields
          if let admin = admin {
            for field in admin.editFields {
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
              AdminFieldRenderer.render(
                effectiveField,
                value: data.values[field.name] ?? field.defaultValue ?? ""
              )
            }
          } else {
            // Raw mode—loop through columns
            for column in editableColumns {
              let isPrimaryKey = primaryKeyColumns.contains(column)
              let isNull = nullColumns.contains(column)
              let value = isNull ? "" : (data.values[column] ?? (column == "_id" ? rowID : ""))
              let showsNullToggle = nullableColumns.contains(column) && !isPrimaryKey
              if showsNullToggle {
                div {
                  Self.renderRawFieldGroup(
                    labelText: column,
                    name: column,
                    value: value,
                    readOnly: isPrimaryKey
                  )
                  CheckboxView(
                    id: "field-\(column)-null",
                    name: "_null_\(column)",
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
                .class("table-editor-field-block")
              } else {
                Self.renderRawFieldGroup(
                  labelText: column,
                  name: column,
                  value: value,
                  readOnly: isPrimaryKey
                )
              }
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
      name: String,
      value: String,
      readOnly: Bool = false
    ) -> [DOM.Node] {
      let isLongText = value.count > 100 || name == "content" || name == "description"
      let isJSON = value.hasPrefix("[") || value.hasPrefix("{")
      FieldView(id: "field-\(name)") {
        labelText
      } input: {
        if usesTextArea(column: name, value: value) {
          TextAreaView(
            id: "field-\(name)",
            name: name,
            placeholder: labelText,
            value: value,
            readonly: readOnly,
            rows: isJSON ? 8 : (isLongText ? 12 : 4),
            autosize: true
          )
        } else {
          TextInputView(
            id: "field-\(name)",
            name: name,
            placeholder: labelText,
            value: value,
            readonly: readOnly
          )
        }
      }
    }
  }
#endif
