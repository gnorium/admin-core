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
    let admin: AnyModelAdmin?
    let config: TableBrowserConfig

    /// - Parameters:
    ///   - tableName: Target table name.
    ///   - data: Initial form values (usually empty for create).
    ///   - columns: Column names when not using a ``ModelAdmin``.
    ///   - admin: Optional model admin for field configs.
    ///   - config: Browser URLs and primary key.
    public init(
      tableName: String,
      data: FormData,
      columns: [String] = [],
      admin: AnyModelAdmin? = nil,
      config: TableBrowserConfig = TableBrowserConfig()
    ) {
      self.tableName = tableName
      self.data = data
      self.columns = columns
      self.admin = admin
      self.config = config
    }

    public func build() -> DOM.Node {
      section {
        // Header
        header {
          h1 { "New Row" }
            .class("table-editor-title")

          p { "Creating a new row in \(tableName)" }
            .class("table-editor-subtitle")
        }
        .class("table-editor-header")

        // Creation form
        form {
          // Fields
          if let admin = admin {
            for field in admin.editFields {
              AdminFieldRenderer.render(
                field,
                value: data.values[field.name] ?? field.defaultValue ?? ""
              )
            }
          } else {
            // Raw mode—loop through columns
            let systemFields = Set([
              "id", "submission_schema_version", "content_hash", "created_at", "updated_at",
            ])
            let editableColumns = columns.filter { !systemFields.contains($0) }

            for column in editableColumns {
              renderFieldGroup(labelText: column, name: column, value: data.values[column] ?? "")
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
                url: config.backURL, size: .large, class: "btn-cancel"
              ),
            ],
            class: "form-actions"
          )
        }
        .action("\(config.baseURL)/\(AdminPathEncoding.segment(tableName))")
        .method(.post)
        .class("table-editor-form")
      }
      .class("table-row-creator-view")
      .style {
        selector("&") {
          display(.flex)
          flexDirection(.column)
          gap(spacing24)
          maxWidth(px(1000))
          margin(0, .auto)
          padding(spacing24)
        }
        descendant(".table-editor-header") {
          display(.flex)
          flexDirection(.column)
          gap(spacing8)
          paddingBottom(spacing24)
          borderBottom(borderWidthBase, .solid, borderColorBase)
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
          paddingTop(spacing24)
          borderTop(borderWidthBase, .solid, borderColorBase)
        }
        descendant(".field-group label") {
          display(.block)
          fontFamily(typographyFontSans)
          fontSize(fontSizeMedium16)
          fontWeight(fontWeightSemiBold)
          color(colorBase)
          marginBottom(spacing8)
        }
      }
    }

    @HTMLBuilder
    private func renderFieldGroup(labelText: String, name: String, value: String) -> [DOM.Node] {
      let isLongText = value.count > 100 || name == "content" || name == "description"
      let isJSON = value.hasPrefix("[") || value.hasPrefix("{")
      FieldView(id: "field-\(name)") {
        labelText
      } input: {
        if isLongText || isJSON {
          TextAreaView(
            id: "field-\(name)",
            name: name,
            placeholder: labelText,
            value: value,
            rows: isJSON ? 8 : 12,
            autosize: true
          )
        } else {
          TextInputView(
            id: "field-\(name)",
            name: name,
            placeholder: labelText,
            value: value
          )
        }
      }
    }
  }
#endif
