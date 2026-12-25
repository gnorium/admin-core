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
        let hasHelpText = !(field.helpText?.isEmpty ?? true)
        let fieldNode = FieldView(id: fieldID, optional: !field.required) {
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
        .build()
        wiredSelectField(
          fieldNode,
          fieldID: fieldID,
          helpTextID: hasHelpText ? "\(fieldID)-help-text" : nil,
          required: field.required
        )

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

    /// Associates a custom `SelectView` (`<div role="combobox">`) with its
    /// visible label, popup listbox (`aria-controls`), optional help text, and
    /// required state without leaving an invalid `<label for>` targeting a
    /// non-labelable `<div>`.
    private static func wiredSelectField(
      _ root: DOM.Node,
      fieldID: String,
      helpTextID: String?,
      required: Bool
    ) -> DOM.Node {
      let defaultLabelID = "\(fieldID)-label"
      let defaultListboxID = "\(fieldID)-listbox"

      var resolvedLabelID = defaultLabelID
      if let labelTarget = firstElement(in: root, matchingClass: "label-control")
        ?? firstElement(in: root, matchingClass: "label-text")
      {
        if labelTarget.tag == "label", attribute("for", in: labelTarget) == fieldID {
          labelTarget.attributes.removeAll { $0.0 == "for" }
        }
        if let existingID = attribute("id", in: labelTarget), !existingID.isEmpty {
          resolvedLabelID = existingID
        } else {
          setAttribute("id", defaultLabelID, on: labelTarget)
        }
      }

      var resolvedListboxID: String?
      if let listbox = firstElement(in: root, matchingClass: "menu-list") {
        if let existingID = attribute("id", in: listbox), !existingID.isEmpty {
          resolvedListboxID = existingID
        } else {
          setAttribute("id", defaultListboxID, on: listbox)
          resolvedListboxID = defaultListboxID
        }
        if attribute("aria-labelledby", in: listbox)?.isEmpty ?? true {
          setAttribute("aria-labelledby", resolvedLabelID, on: listbox)
        }
      }

      if let handle = firstElement(in: root, matchingClass: "select-handle") {
        if attribute("aria-labelledby", in: handle)?.isEmpty ?? true {
          setAttribute("aria-labelledby", resolvedLabelID, on: handle)
        }
        if let listboxID = resolvedListboxID,
          attribute("aria-controls", in: handle)?.isEmpty ?? true
        {
          setAttribute("aria-controls", listboxID, on: handle)
        }
        if let helpTextID, attribute("aria-describedby", in: handle)?.isEmpty ?? true {
          setAttribute("aria-describedby", helpTextID, on: handle)
        }
        if required, attribute("aria-required", in: handle)?.isEmpty ?? true {
          setAttribute("aria-required", "true", on: handle)
        }
      }

      return root
    }

    private static func firstElement(in node: DOM.Node, matchingClass className: String) -> DOM.Element? {
      if let fragment = node as? DOM.DocumentFragment {
        for child in fragment.children {
          if let match = firstElement(in: child, matchingClass: className) {
            return match
          }
        }
        return nil
      }
      guard let element = node as? DOM.Element else { return nil }
      if hasClass(className, in: element) { return element }
      for child in element.children {
        if let match = firstElement(in: child, matchingClass: className) {
          return match
        }
      }
      return nil
    }

    private static func attribute(_ name: String, in element: DOM.Element) -> String? {
      element.attributes.first(where: { $0.0 == name })?.1
    }

    private static func hasClass(_ className: String, in element: DOM.Element) -> Bool {
      guard let classes = attribute("class", in: element) else { return false }
      return classes.split(whereSeparator: \.isWhitespace).contains(Substring(className))
    }

    private static func setAttribute(_ name: String, _ value: String, on element: DOM.Element) {
      if let index = element.attributes.firstIndex(where: { $0.0 == name }) {
        element.attributes[index] = (name, value)
      } else {
        element.attributes.append((name, value))
      }
    }
  }
#endif
