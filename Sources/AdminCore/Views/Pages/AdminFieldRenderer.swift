import EmbeddedSwiftUtilities

/// Reversible URL path-segment encoder and decoder for admin console routes.
///
/// Escapes RFC 3986 dot-segments (`"."`, `".."`) and tilde-prefixed
/// dot-segments (`"~."`, `"~.."`, ...) with a leading ASCII tilde (`~`) before
/// uppercase `%XX` percent-encoding, so primary keys such as `"."` or `".."`
/// never normalize to parent or sibling routes.
///
/// Compiled for both `#if SERVER` and `#if CLIENT` (Embedded Swift WASI):
/// operates strictly on UTF-8 byte arrays without `Foundation` or Unicode
/// stdlib string comparisons.
public enum AdminPathEncoding {
  /// Encodes a single decoded path segment using the collision-free tilde-prefix
  /// dot-segment bijection (`"."` -> `"~."`, `".."` -> `"~.."`, `"~."` -> `"~~."`,
  /// `"~.."` -> `"~~.."`) followed by uppercase `%XX` percent-encoding for bytes
  /// outside `A-Z a-z 0-9 - _ . ! ~ * ' ( )`.
  public static func segment(_ raw: String) -> String {
    let rawBytes = Array(raw.utf8)
    if rawBytes.isEmpty { return raw }
    let bytes = escapeDotSegmentBytes(rawBytes)
    var needsEncoding = false
    for byte in bytes {
      if !isUnreservedSegmentByte(byte) {
        needsEncoding = true
        break
      }
    }
    if !needsEncoding {
      return bytes.count == rawBytes.count ? raw : String(decoding: bytes, as: UTF8.self)
    }
    var out: [UInt8] = []
    out.reserveCapacity(bytes.count + 16)
    for byte in bytes {
      if isUnreservedSegmentByte(byte) {
        out.append(byte)
      } else {
        out.append(0x25)  // '%'
        out.append(uppercaseHex(byte >> 4))
        out.append(uppercaseHex(byte & 0x0F))
      }
    }
    return String(decoding: out, as: UTF8.self)
  }

  /// Reverses the tilde-prefix dot-segment bijection on an already
  /// percent-decoded path segment (such as a Vapor route parameter) without
  /// decoding `%` escapes.
  public static func unescapeDotSegment(_ decodedSegment: String) -> String {
    let bytes = Array(decodedSegment.utf8)
    let unescaped = unescapeDotSegmentBytes(bytes)
    if unescaped.count == bytes.count {
      return decodedSegment
    }
    return String(decoding: unescaped, as: UTF8.self)
  }

  /// Single-pass percent-decoder for a raw encoded path segment, followed by
  /// `unescapeDotSegmentBytes(_:)`. Invalid `%` escapes are preserved verbatim;
  /// if percent-decoding produces invalid UTF-8, returns `encodedSegment`
  /// unchanged.
  public static func decodeSegment(_ encodedSegment: String) -> String {
    let bytes = Array(encodedSegment.utf8)
    var hasPercent = false
    for byte in bytes {
      if byte == 0x25 {
        hasPercent = true
        break
      }
    }
    let decoded: [UInt8]
    if hasPercent {
      var out: [UInt8] = []
      out.reserveCapacity(bytes.count)
      var index = 0
      while index < bytes.count {
        if bytes[index] == 0x25, index + 2 < bytes.count,
          let hi = hexValue(bytes[index + 1]), let lo = hexValue(bytes[index + 2])
        {
          out.append((hi << 4) | lo)
          index += 3
        } else {
          out.append(bytes[index])
          index += 1
        }
      }
      guard isValidUTF8(out) else { return encodedSegment }
      decoded = out
    } else {
      decoded = bytes
    }
    let unescaped = unescapeDotSegmentBytes(decoded)
    if !hasPercent && unescaped.count == bytes.count {
      return encodedSegment
    }
    return String(decoding: unescaped, as: UTF8.self)
  }

  /// Collision-free reversible `[UInt8]` bijection escaping dot-segments
  /// (`"."`, `".."`) and any tilde-prefixed dot-segments (`~*` + `"."` | `".."`)
  /// by prepending one ASCII tilde (`0x7E`): `"."` -> `"~."`, `".."` -> `"~.."`,
  /// `"~."` -> `"~~."`, `"~.."` -> `"~~.."`. All other identifiers pass unchanged.
  internal static func escapeDotSegmentBytes(_ bytes: [UInt8]) -> [UInt8] {
    var tildes = 0
    while tildes < bytes.count && bytes[tildes] == 0x7E {
      tildes += 1
    }
    guard isDotTail(bytes, from: tildes) else { return bytes }
    var out: [UInt8] = []
    out.reserveCapacity(bytes.count + 1)
    out.append(0x7E)
    for byte in bytes {
      out.append(byte)
    }
    return out
  }

  /// Inverse of `escapeDotSegmentBytes(_:)`: strips one leading ASCII tilde
  /// (`0x7E`) from any `~+` + (`"."` | `".."`) byte sequence. Leaves bare `"."`,
  /// `".."`, and all other segments unchanged.
  internal static func unescapeDotSegmentBytes(_ bytes: [UInt8]) -> [UInt8] {
    var tildes = 0
    while tildes < bytes.count && bytes[tildes] == 0x7E {
      tildes += 1
    }
    guard tildes >= 1, isDotTail(bytes, from: tildes) else { return bytes }
    var out: [UInt8] = []
    out.reserveCapacity(bytes.count - 1)
    var index = 1
    while index < bytes.count {
      out.append(bytes[index])
      index += 1
    }
    return out
  }

  private static func isDotTail(_ bytes: [UInt8], from offset: Int) -> Bool {
    let remaining = bytes.count - offset
    if remaining == 1 {
      return bytes[offset] == 0x2E
    }
    if remaining == 2 {
      return bytes[offset] == 0x2E && bytes[offset + 1] == 0x2E
    }
    return false
  }

  private static func isUnreservedSegmentByte(_ byte: UInt8) -> Bool {
    if (byte >= 0x41 && byte <= 0x5A)  // A-Z
      || (byte >= 0x61 && byte <= 0x7A)  // a-z
      || (byte >= 0x30 && byte <= 0x39)  // 0-9
    {
      return true
    }
    switch byte {
    case 0x2D, 0x5F, 0x2E, 0x21, 0x7E, 0x2A, 0x27, 0x28, 0x29:  // - _ . ! ~ * ' ( )
      return true
    default:
      return false
    }
  }

  private static func uppercaseHex(_ nibble: UInt8) -> UInt8 {
    nibble < 10 ? (0x30 &+ nibble) : (0x41 &+ (nibble &- 10))
  }

  private static func hexValue(_ byte: UInt8) -> UInt8? {
    if byte >= 0x30 && byte <= 0x39 { return byte &- 0x30 }
    if byte >= 0x41 && byte <= 0x46 { return byte &- 0x41 &+ 10 }
    if byte >= 0x61 && byte <= 0x66 { return byte &- 0x61 &+ 10 }
    return nil
  }
}

#if SERVER
  import DOMBuilder
  import HTMLBuilder
  import WebComponents
  import WebTypes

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
