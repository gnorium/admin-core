#if SERVER
  import DOMBuilder
  import Foundation
  import HTMLBuilder
  import WebComponents
  import WebTypes

  public enum AdminPathEncoding {
    private static let segmentAllowed = CharacterSet.urlPathAllowed.subtracting(
      CharacterSet(charactersIn: "/")
    )

    public static func segment(_ raw: String) -> String {
      raw.addingPercentEncoding(withAllowedCharacters: segmentAllowed) ?? raw
    }
  }

  enum AdminFieldRenderer {
    @HTMLBuilder
    static func render(_ field: FieldConfig, value: String) -> [DOM.Node] {
      let fieldID = "field-\(field.name)"
      let placeholder = field.placeholder ?? field.label

      switch field.fieldType {
      case .hidden:
        input()
          .type(.hidden)
          .id(fieldID)
          .name(field.name)
          .value(value)

      case .checkbox:
        let isChecked = value == "true" || value == "1" || value == "on"
        FieldView(id: fieldID, optional: !field.required) {
          field.label
        } input: {
          CheckboxView(
            id: fieldID,
            name: field.name,
            value: true,
            checked: isChecked,
            disabled: field.readOnly,
            required: field.required
          ) {
            field.label
          }
        } helpText: {
          if let help = field.helpText, !help.isEmpty {
            help
          }
        }

      case .select:
        let items: [MenuItemView.MenuItemData] = (field.options ?? []).map { optionValue, optionLabel in
          MenuItemView.MenuItemData(value: optionValue, label: optionLabel)
        }
        FieldView(id: fieldID, optional: !field.required) {
          field.label
        } input: {
          SelectView(
            id: fieldID,
            name: field.name,
            menuItems: items,
            selectedValue: value.isEmpty ? nil : value,
            defaultLabel: placeholder,
            disabled: field.readOnly
          )
        } helpText: {
          if let help = field.helpText, !help.isEmpty {
            help
          }
        }

      case .textarea, .markdown:
        FieldView(id: fieldID, optional: !field.required) {
          field.label
        } input: {
          TextAreaView(
            id: fieldID,
            name: field.name,
            placeholder: placeholder,
            value: value,
            readonly: field.readOnly,
            required: field.required,
            rows: field.fieldType == .markdown ? 14 : 8,
            autosize: true
          )
        } helpText: {
          if let help = field.helpText, !help.isEmpty {
            help
          }
        }

      case .email, .url, .password, .number, .date, .datetime, .text, .slug, .tags, .multiSelect:
        let inputType: TextInputView.InputType = switch field.fieldType {
        case .email: .email
        case .url: .url
        case .password: .password
        case .number: .number
        case .date: .date
        case .datetime: .datetimeLocal
        default: .text
        }
        FieldView(id: fieldID, optional: !field.required) {
          field.label
        } input: {
          TextInputView(
            id: fieldID,
            name: field.name,
            placeholder: placeholder,
            value: value,
            type: inputType,
            readonly: field.readOnly,
            required: field.required
          )
        } helpText: {
          if let help = field.helpText, !help.isEmpty {
            help
          }
        }
      }
    }
  }
#endif
