#if SERVER
  import CSSBuilder
  import DesignTokens
  import DOMBuilder
  import HTMLBuilder
  import WebComponents
  import WebTypes

  /// Create form for inserting a new database table row.
  public struct TableRowCreatorView: HTMLContent {
    let tableName: String
    let data: FormData
    let columns: [String]
    let columnMetadata: [TableColumnMetadata]
    let admin: AnyModelAdmin?
    let config: TableBrowserConfig

    /// - Parameters:
    ///   - tableName: Target table name.
    ///   - data: Initial form values (usually empty for create).
    ///   - columns: Column names when `columnMetadata` and `admin` are omitted.
    ///   - columnMetadata: Schema-derived column metadata; excludes strictly `isGenerated || isReadOnly`.
    ///   - admin: Optional model admin for field configs.
    ///   - config: Browser URLs and primary key.
    public init(
      tableName: String,
      data: FormData,
      columns: [String] = [],
      columnMetadata: [TableColumnMetadata] = [],
      admin: AnyModelAdmin? = nil,
      config: TableBrowserConfig = TableBrowserConfig()
    ) {
      self.tableName = tableName
      self.data = data
      self.columns = columns
      self.columnMetadata = columnMetadata
      self.admin = admin
      self.config = config
    }

    public func build() -> DOM.Node {
      let hasExplicitMetadata = !columnMetadata.isEmpty
      let resolvedColumns: [TableColumnMetadata] =
        hasExplicitMetadata
        ? columnMetadata
        : columns.map { TableColumnMetadata(name: $0) }
      let editableColumns = resolvedColumns.filter { !$0.isGenerated && !$0.isReadOnly }
      let canSubmit = !config.baseURL.isEmpty && !tableName.isEmpty

      return section {
        // Header
        header {
          h1 { "New Row" }
            .class("table-editor-title")

          p { tableName.isEmpty ? "Creating a new row" : "Creating a new row in \(tableName)" }
            .class("table-editor-subtitle")
        }
        .class("table-editor-header")

        // Creation form (omitted when table route is unavailable)
        if canSubmit {
          form {
            // Fields
            if let admin = admin {
              for field in admin.editFields {
                AdminFieldRenderer.render(
                  field,
                  value: data.values[field.name] ?? field.defaultValue ?? "",
                  multiValues: data.multiValues[field.name] ?? [],
                  isCreate: true
                )
              }
            } else {
              // Raw mode — strictly governed by schema-derived metadata,
              // never hiding ordinary columns named `"id"`.
              for col in editableColumns {
                let isRequired = hasExplicitMetadata && !col.isNullable && !col.hasDefault
                TableRowEditorView.renderRawFieldGroup(
                  labelText: col.name,
                  name: col.name,
                  value: data.values[col.name] ?? "",
                  readOnly: false,
                  required: isRequired
                )
              }
            }

            // Action buttons
            ButtonGroupView(
              buttons: [
                .init(
                  value: "create", label: "Create",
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
          .action(AdminPathEncoding.join(config.baseURL, [AdminPathEncoding.segment(tableName)]))
          .method(.post)
          .class("table-editor-form")
        } else {
          AlertView(color: .orange, allowUserDismiss: false) {
            "This table is not configured for row creation."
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
      .class("table-row-creator-view")
      .style {
        selector("&") {
          display(.flex)
          flexDirection(.column)
          gap(spacing24)
          maxWidth(px(1000))
          marginInline(.auto)
          padding(spacing24)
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
        descendant(".form-actions") {
          width(perc(100))
          gap(spacing16)
          paddingBlockStart(spacing24)
          borderBlockStart(borderWidthBase, .solid, borderColorSubtle)
        }
      }
    }
  }
#endif
