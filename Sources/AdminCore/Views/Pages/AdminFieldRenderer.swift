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

  /// Normalizes an admin base URL by trimming ASCII whitespace and stripping
  /// redundant trailing `/` (`0x2F`) bytes while preserving a single `"/"` root
  /// mount and returning `""` when blank.
  ///
  /// Safe for Embedded Swift WASI (raw UTF-8 bytes only).
  public static func normalizedBaseURL(_ raw: String) -> String {
    let bytes = Array(raw.utf8)
    var start = 0
    var end = bytes.count
    while start < end && isASCIIWhitespaceByte(bytes[start]) {
      start += 1
    }
    while end > start && isASCIIWhitespaceByte(bytes[end - 1]) {
      end -= 1
    }
    guard start < end else { return "" }
    var trimmedEnd = end
    while trimmedEnd > start + 1 && bytes[trimmedEnd - 1] == 0x2F {
      trimmedEnd -= 1
    }
    if start == 0 && trimmedEnd == bytes.count {
      return raw
    }
    return String(decoding: bytes[start..<trimmedEnd], as: UTF8.self)
  }

  /// Joins a base URL and pre-encoded path segments with single `/` separators,
  /// stripping trailing `/` (`0x2F`) bytes from `base` so a `"/"` root mount or
  /// trailing-slash base never emits protocol-relative `"//..."` URLs.
  ///
  /// Returns `""` when `base` is empty after trimming ASCII whitespace.
  /// Safe for Embedded Swift WASI (raw UTF-8 bytes and `EmbeddedSwiftUtilities`).
  public static func join(_ base: String, _ segments: [String]) -> String {
    let normalized = normalizedBaseURL(base)
    guard !stringIsEmpty(normalized) else { return "" }
    let baseBytes = Array(normalized.utf8)
    var baseEnd = baseBytes.count
    while baseEnd > 0 && baseBytes[baseEnd - 1] == 0x2F {
      baseEnd -= 1
    }
    let prefix =
      baseEnd == baseBytes.count
      ? normalized
      : String(decoding: baseBytes[0..<baseEnd], as: UTF8.self)

    var parts: [String] = [prefix]
    parts.reserveCapacity(1 + segments.count * 2)
    var appendedSegment = false
    for segment in segments {
      let segBytes = Array(segment.utf8)
      var segStart = 0
      while segStart < segBytes.count && segBytes[segStart] == 0x2F {
        segStart += 1
      }
      guard segStart < segBytes.count else { continue }
      let cleanSegment =
        segStart == 0
        ? segment
        : String(decoding: segBytes[segStart..<segBytes.count], as: UTF8.self)
      parts.append("/")
      parts.append(cleanSegment)
      appendedSegment = true
    }
    if !appendedSegment {
      return normalized
    }
    return stringJoin(parts, separator: "")
  }

  private static func isASCIIWhitespaceByte(_ byte: UInt8) -> Bool {
    byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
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

/// Disjoint structured form-field namespaces for row editing.
///
/// Column names are encoded via ``AdminPathEncoding/segment(_:)`` inside bracketed
/// prefixes so no SQL column (`_id`, `_row_version`, `_null_foo`, `__gnorium_meta[id]`,
/// etc.) can collide with row identity, optimistic-locking, or NULL metadata.
/// Compiled for both `#if SERVER` and `#if CLIENT` (Embedded Swift WASI).
public enum AdminRowEditForm {
  public static let metaPrefix = "__gnorium_meta["
  public static let metaID = "__gnorium_meta[id]"
  public static let metaRowVersion = "__gnorium_meta[row_version]"
  public static let metaChanged = "__gnorium_meta[changed]"
  public static let columnPrefix = "__gnorium_col["
  public static let nullPrefix = "__gnorium_null["
  public static let origHashPrefix = "__gnorium_orig_hash["

  /// Form parameter name for a column's value (`__gnorium_col[<seg>]`).
  public static func columnKey(_ column: String) -> String {
    stringJoin([columnPrefix, AdminPathEncoding.segment(column), "]"], separator: "")
  }

  /// Form parameter name for a column's explicit SQL NULL checkbox (`__gnorium_null[<seg>]`).
  public static func nullKey(_ column: String) -> String {
    stringJoin([nullPrefix, AdminPathEncoding.segment(column), "]"], separator: "")
  }

  /// Form parameter name for an optional column baseline digest (`__gnorium_orig_hash[<seg>]`).
  public static func origHashKey(_ column: String) -> String {
    stringJoin([origHashPrefix, AdminPathEncoding.segment(column), "]"], separator: "")
  }

  /// Exact UTF-8 byte equality (never applies Unicode canonical folding).
  public static func utf8Equal(_ lhs: String, _ rhs: String) -> Bool {
    lhs.utf8.elementsEqual(rhs.utf8)
  }

  /// Replaces HTML form CRLF (`\r\n`) pairs with LF (`\n`) using UTF-8 bytes.
  public static func normalizeCRLF(_ value: String) -> String {
    let bytes = Array(value.utf8)
    var out: [UInt8] = []
    out.reserveCapacity(bytes.count)
    var i = 0
    while i < bytes.count {
      if bytes[i] == 0x0D && i + 1 < bytes.count && bytes[i + 1] == 0x0A {
        out.append(0x0A)
        i += 2
      } else {
        out.append(bytes[i])
        i += 1
      }
    }
    return String(decoding: out, as: UTF8.self)
  }

  /// True when `lhs` and `rhs` match after normalizing `\r\n` to `\n` (for untouched no-JS form values).
  public static func crlfNormalizedEqual(_ lhs: String, _ rhs: String) -> Bool {
    normalizeCRLF(lhs).utf8.elementsEqual(normalizeCRLF(rhs).utf8)
  }
}

/// Pure UTF-8 slug generator shared by `AdminFieldHydration` and host unit tests.
public enum AdminSlugGenerator {
  public static func slugify(_ raw: String) -> String {
    let bytes = Array(raw.utf8)
    var out: [UInt8] = []
    out.reserveCapacity(bytes.count)
    var pendingSeparator = false

    for byte in bytes {
      if byte >= 0x41 && byte <= 0x5A {  // A-Z
        if pendingSeparator && !out.isEmpty { out.append(0x2D) }
        pendingSeparator = false
        out.append(byte &+ 32)
      } else if (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x30 && byte <= 0x39) || byte >= 0x80 {
        if pendingSeparator && !out.isEmpty { out.append(0x2D) }
        pendingSeparator = false
        out.append(byte)
      } else if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x2D
        || byte == 0x5F || byte == 0x2F || byte == 0x2E || byte == 0x2C || byte == 0x3A
        || byte == 0x3B || byte == 0x21 || byte == 0x3F || byte == 0x28 || byte == 0x29
        || byte == 0x5B || byte == 0x5D || byte == 0x7B || byte == 0x7D
      {
        pendingSeparator = !out.isEmpty
      } else {
        // Other ASCII punctuation acts as word break.
        pendingSeparator = !out.isEmpty
      }
    }

    return String(decoding: out, as: UTF8.self)
  }
}

#if SERVER
  import CSSBuilder
  import DesignTokens
  import DOMBuilder
  import HTMLBuilder
  import WebComponents
  import WebTypes

  enum AdminFieldRenderer {
    @HTMLBuilder
    static func render(
      _ field: FieldConfig,
      value: String,
      multiValues: [String] = [],
      isCreate: Bool = false,
      nameOverride: String? = nil
    ) -> [DOM.Node] {
      let fieldID = "field-\(field.name)"
      let effectiveName = nameOverride ?? field.name
      let placeholder = field.placeholder ?? field.label

      switch field.fieldType {
      case .hidden:
        input()
          .type(.hidden)
          .id(fieldID)
          .name(effectiveName)
          .value(value)

      case .checkbox:
        let isChecked = value == "true" || value == "1" || value == "on"
        CheckboxView(
          id: fieldID,
          name: effectiveName,
          value: true,
          checked: isChecked,
          disabled: field.readOnly,
          required: field.required
        ) {
          field.label
        } description: {
          if let help = field.helpText, !help.isEmpty {
            help
          }
        }
        if !field.readOnly {
          input()
            .type(.hidden)
            .name(effectiveName)
            .value("false")
            .disabled(isChecked)
            .class("admin-checkbox-unchecked-value")
            .data("checkbox-for", fieldID)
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
            name: effectiveName,
            menuItems: items,
            selectedValue: value.isEmpty ? nil : value,
            defaultLabel: placeholder,
            disabled: field.readOnly,
            ariaRequired: field.required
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

      case .multiSelect:
        let effectiveSelected = !multiValues.isEmpty ? multiValues : (value.isEmpty ? [] : [value])
        let selectedSet = Set(effectiveSelected)
        FieldView(id: fieldID, optional: !field.required) {
          field.label
        } input: {
          div {
            var selectEl = select {
              for (optionValue, optionLabel) in field.options ?? [] {
                option(optionLabel)
                  .value(optionValue)
                  .selected(selectedSet.contains(optionValue))
              }
            }
            .id(fieldID)
            .name(effectiveName)
            .multiple(true)
            .required(field.required && !field.readOnly)
            .class("admin-multiselect-control")
            if field.readOnly {
              selectEl = selectEl.disabled(true).addingAttribute("aria-disabled", "true")
            }
            selectEl
            if field.readOnly {
              for selectedValue in effectiveSelected {
                input()
                  .type(.hidden)
                  .name(effectiveName)
                  .value(selectedValue)
              }
            }
          }
          .class("admin-multiselect-field")
          .style {
            selector("&") {
              display(.flex)
              flexDirection(.column)
              gap(spacing8)
            }
            descendant(".admin-multiselect-control") {
              width(perc(100))
              minHeight(px(96))
              padding(spacing8)
              fontFamily(typographyFontSans)
              fontSize(fontSizeMedium16)
              lineHeight(lineHeightSmall22)
              color(colorBase)
              backgroundColor(backgroundColorBase)
              border(borderWidthBase, .solid, borderColorInputBinary)
              borderRadius(borderRadiusBase)
            }
            descendant(".admin-multiselect-control:disabled") {
              backgroundColor(backgroundColorDisabled)
              borderColor(borderColorDisabled)
              cursor(cursorNotAllowed)
            }
            descendant(".admin-multiselect-control:focus-visible") {
              borderColor(borderColorBlueFocus)
              outline(borderWidthThick, .solid, borderColorBlueFocus)
              outlineOffset(borderWidthBase)
            }
          }
        } helpText: {
          if let help = field.helpText, !help.isEmpty {
            help
          }
        }

      case .tags:
        let effectiveTags = !multiValues.isEmpty ? multiValues : (value.isEmpty ? [] : [value])
        FieldView(id: fieldID, optional: !field.required, isFieldset: true) {
          field.label
        } input: {
          div {
            div {
              for tag in effectiveTags {
                div {
                  span { tag }
                    .class("admin-tag-label")
                  input()
                    .type(.hidden)
                    .name(effectiveName)
                    .value(tag)
                  if !field.readOnly {
                    button { "−" }
                      .type(.button)
                      .class("admin-tag-remove")
                      .ariaLabel("Remove \(tag)")
                  }
                }
                .class("admin-tag-chip")
              }
            }
            .class("admin-tags-list")

            if !field.readOnly {
              div {
                input()
                  .type(.text)
                  .id("\(fieldID)-add")
                  .placeholder(placeholder)
                  .required(field.required && effectiveTags.isEmpty)
                  .class("admin-tags-input")
                  .ariaLabel("Add \(field.label)")
                button { "+ Tag" }
                  .type(.button)
                  .class("admin-tag-add")
              }
              .class("admin-tags-entry")
            }
          }
          .class("admin-tags-field")
          .data("field-name", effectiveName)
          .data("required", field.required ? "true" : "false")
          .data("readonly", field.readOnly ? "true" : "false")
          .style {
            selector("&") {
              display(.flex)
              flexDirection(.column)
              gap(spacing8)
            }
            descendant(".admin-tags-list") {
              display(.flex)
              flexWrap(.wrap)
              gap(spacing8)
            }
            descendant(".admin-tag-chip") {
              display(.inlineFlex)
              alignItems(.center)
              gap(spacing8)
              paddingBlock(spacing4)
              paddingInline(spacing8)
              backgroundColor(backgroundColorNeutralSubtle)
              border(borderWidthBase, .solid, borderColorSubtle)
              borderRadius(borderRadiusBase)
              fontFamily(typographyFontSans)
              fontSize(fontSizeMedium16)
              color(colorBase)
            }
            descendant(".admin-tag-remove") {
              display(.inlineFlex)
              alignItems(.center)
              justifyContent(.center)
              minWidth(px(24))
              minHeight(px(24))
              border(.none)
              backgroundColor(.transparent)
              color(colorSubtle)
              cursor(.pointer)
              padding(0)
              fontSize(fontSizeMedium16)
              lineHeight(lineHeightSmall22)
              borderRadius(borderRadiusMinimal)
              pseudoClass(.focusVisible) {
                outline(borderWidthThick, .solid, borderColorBlueFocus)
                outlineOffset(borderWidthBase)
              }
            }
            descendant(".admin-tags-entry") {
              display(.flex)
              gap(spacing8)
              alignItems(.center)
            }
            descendant(".admin-tags-input") {
              flex(1)
              minWidth(0)
              padding(spacing12)
              fontFamily(typographyFontSans)
              fontSize(fontSizeMedium16)
              lineHeight(lineHeightSmall22)
              color(colorBase)
              backgroundColor(backgroundColorBase)
              border(borderWidthBase, .solid, borderColorInputBinary)
              borderRadius(borderRadiusBase)
              pseudoClass(.focusVisible) {
                borderColor(borderColorBlueFocus)
                outline(borderWidthThick, .solid, borderColorBlueFocus)
                outlineOffset(borderWidthBase)
              }
            }
            descendant(".admin-tag-add") {
              paddingBlock(spacing12)
              paddingInline(spacing16)
              fontFamily(typographyFontSans)
              fontSize(fontSizeMedium16)
              fontWeight(fontWeightSemiBold)
              color(colorBase)
              backgroundColor(backgroundColorBase)
              border(borderWidthBase, .solid, borderColorInputBinary)
              borderRadius(borderRadiusBase)
              cursor(.pointer)
              whiteSpace(.nowrap)
              pseudoClass(.focusVisible) {
                outline(borderWidthThick, .solid, borderColorBlueFocus)
                outlineOffset(borderWidthBase)
              }
            }
          }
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
            name: effectiveName,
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

      case .slug:
        var slugAttributes: [(String, String)] = []
        if let source = field.slugSource, !source.isEmpty {
          slugAttributes.append(("data-slug-source", source))
          slugAttributes.append(("data-slug-source-id", "field-\(source)"))
          slugAttributes.append(("data-slug-mode", isCreate ? "create" : "edit"))
          if !isCreate || !value.isEmpty {
            slugAttributes.append(("data-slug-manual", "true"))
          }
        }
        FieldView(id: fieldID, optional: !field.required) {
          field.label
        } input: {
          TextInputView(
            id: fieldID,
            name: effectiveName,
            placeholder: placeholder,
            value: value,
            type: .text,
            readonly: field.readOnly,
            required: field.required,
            inputAttributes: slugAttributes
          )
        } helpText: {
          if let help = field.helpText, !help.isEmpty {
            help
          }
        }

      case .email, .url, .password, .number, .date, .datetime, .text:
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
            name: effectiveName,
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

      if required, let selectView = firstElement(in: root, matchingClass: "select-view") {
        setAttribute("data-required", "true", on: selectView)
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

/// Pure draft-commit and required-validation logic shared by tag input actions
/// (`Enter`, `+ Tag`) and synchronous form submission across create and edit forms.
internal enum AdminTagFieldDraftLogic {
  internal struct CommitOutcome {
    /// Nonempty trimmed tag to append as a committed chip, or `nil` when blank.
    internal let committedTag: String?
    /// Resulting committed tag count after applying the draft.
    internal let committedCount: Int
    /// Whether the draft input must retain the HTML `required` attribute.
    internal let requiresInput: Bool
    /// Whether the tag field satisfies its required constraint for submission.
    internal let isValidForSubmission: Bool
    /// Whether the draft text input should be cleared.
    internal let shouldClearDraft: Bool
  }

  internal static func evaluateCommit(
    draft: String,
    existingCommittedCount: Int,
    fieldName: String,
    isRequired: Bool,
    clearWhitespaceDraft: Bool
  ) -> CommitOutcome {
    let trimmed = stringTrim(draft)
    let canCommit = !stringIsEmpty(trimmed) && !stringIsEmpty(fieldName)
    let committedTag: String? = canCommit ? trimmed : nil
    let count = existingCommittedCount + (canCommit ? 1 : 0)
    let requiresInput = isRequired && count == 0
    let isValid = !isRequired || count > 0
    let shouldClearDraft = canCommit || (clearWhitespaceDraft && !stringIsEmpty(draft))
    return CommitOutcome(
      committedTag: committedTag,
      committedCount: count,
      requiresInput: requiresInput,
      isValidForSubmission: isValid,
      shouldClearDraft: shouldClearDraft
    )
  }
}

#if CLIENT
  import DOMBuilder
  import HTMLBuilder
  import WebAPIs
  import WebTypes

  /// Client hydration for admin form fields rendered by `AdminFieldRenderer`:
  /// - Tag chip creation/removal submitting repeated `<input type="hidden">` values
  /// - Slug auto-generation from `data-slug-source-id` during create until manual edit
  /// - Required `SelectView` validation with inline error, `aria-invalid`, and focus
  public class AdminFieldHydration: @unchecked Sendable {
    public static nonisolated(unsafe) var instance: AdminFieldHydration?

    public static func hydrateIfPresent() {
      let hasTags = document.querySelector(".admin-tags-field") != nil
      let hasSlug = document.querySelector("input[data-slug-source-id]") != nil
      let hasRequiredSelect = document.querySelector(".select-view[data-required='true']") != nil
      let hasCheckboxFallback = document.querySelector("input[type='hidden'].admin-checkbox-unchecked-value") != nil
      guard hasTags || hasSlug || hasRequiredSelect || hasCheckboxFallback else { return }
      if let instance {
        instance.hydrateAll()
      } else {
        instance = AdminFieldHydration()
      }
    }

    public init() {
      hydrateAll()
    }

    private func hydrateAll() {
      hydrateTagFields()
      hydrateSlugFields()
      hydrateRequiredSelects()
      hydrateCheckboxFallbacks()
    }

    internal static func syncCheckboxHiddenInputs(in scope: DOM.Element) {
      for hidden in scope.querySelectorAll("input[type='hidden'].admin-checkbox-unchecked-value") {
        guard let checkboxID = hidden.getAttribute(data("checkbox-for")),
          !stringIsEmpty(checkboxID)
        else { continue }
        var checkboxEl: DOM.Element?
        for candidate in scope.querySelectorAll("input[type='checkbox']") {
          if let candidateID = candidate.getAttribute("id"), stringEquals(candidateID, checkboxID) {
            checkboxEl = candidate
            break
          }
        }
        if checkboxEl == nil {
          checkboxEl = document.getElementById(checkboxID)
        }
        guard let checkbox = checkboxEl as? HTML.HTMLInputElement else { continue }
        hidden.setDisabled(checkbox.checked)
      }
    }

    private func hydrateCheckboxFallbacks() {
      for hidden in document.querySelectorAll("input[type='hidden'].admin-checkbox-unchecked-value") {
        guard !stringEquals(hidden.getAttribute(data("checkbox-fallback-hydrated")) ?? "", "true"),
          let checkboxID = hidden.getAttribute(data("checkbox-for")),
          !stringIsEmpty(checkboxID)
        else { continue }

        let scope = hidden.closest("form")
        var checkboxEl: DOM.Element?
        if let scope {
          for candidate in scope.querySelectorAll("input[type='checkbox']") {
            if let candidateID = candidate.getAttribute("id"), stringEquals(candidateID, checkboxID) {
              checkboxEl = candidate
              break
            }
          }
        }
        if checkboxEl == nil {
          checkboxEl = document.getElementById(checkboxID)
        }
        guard let checkbox = checkboxEl as? HTML.HTMLInputElement else { continue }
        hidden.setAttribute(data("checkbox-fallback-hydrated"), "true")
        hidden.setDisabled(checkbox.checked)
        _ = checkbox.addEventListener(.change) { _ in
          hidden.setDisabled(checkbox.checked)
        }
      }
    }

    private static func syncTagFieldRequired(in field: DOM.Element) {
      let isRequired = stringEquals(field.getAttribute(data("required")) ?? "", "true")
      guard isRequired,
        let listEl = field.querySelector(".admin-tags-list"),
        let inputEl = field.querySelector(".admin-tags-input") as? HTML.HTMLInputElement
      else { return }
      let count = listEl.querySelectorAll(".admin-tag-chip").count
      if count == 0 {
        _ = inputEl.setAttribute("required", "required")
      } else {
        inputEl.removeAttribute("required")
      }
    }

    private static func tagFieldErrorID(for inputEl: HTML.HTMLInputElement) -> String {
      let inputID = inputEl.getAttribute("id") ?? "tags"
      return stringJoin([inputID, "-required-error"], separator: "")
    }

    private static func clearTagFieldError(in field: DOM.Element, inputEl: HTML.HTMLInputElement) {
      let errorID = tagFieldErrorID(for: inputEl)
      inputEl.removeAttribute("aria-invalid")
      field.removeAttribute("data-status")
      if let existing = field.querySelector(".admin-tags-error") {
        existing.remove()
      }
      if let describedBy = inputEl.getAttribute("aria-describedby") {
        let parts = stringSplit(describedBy, separator: " ").filter {
          !stringIsEmpty($0) && !stringEquals($0, errorID)
        }
        if parts.isEmpty {
          inputEl.removeAttribute("aria-describedby")
        } else {
          _ = inputEl.setAttribute("aria-describedby", stringJoin(parts, separator: " "))
        }
      }
    }

    private static func showTagFieldError(in field: DOM.Element, inputEl: HTML.HTMLInputElement) {
      let errorID = tagFieldErrorID(for: inputEl)
      _ = inputEl.setAttribute("aria-invalid", "true")
      _ = field.setAttribute("data-status", "error")
      if field.querySelector(".admin-tags-error") == nil {
        let errorEl = document.createElement("p")
        _ = errorEl.setAttribute("id", errorID)
        _ = errorEl.setAttribute("class", "admin-tags-error")
        _ = errorEl.setAttribute("role", "alert")
        errorEl.textContent = "Add at least one tag."
        field.appendChild(errorEl)
      }
      let existing = inputEl.getAttribute("aria-describedby") ?? ""
      let parts = stringSplit(existing, separator: " ").filter { !stringIsEmpty($0) }
      if !parts.contains(where: { stringEquals($0, errorID) }) {
        var updated = parts
        updated.append(errorID)
        _ = inputEl.setAttribute("aria-describedby", stringJoin(updated, separator: " "))
      }
    }

    /// Commits a nonempty trimmed tag draft into a hidden-input chip synchronously.
    /// Shared by Enter, `+ Tag`, and form submission so all three paths behave identically.
    @discardableResult
    internal static func commitTagDraft(
      in field: DOM.Element,
      clearWhitespaceDraft: Bool,
      dispatchChange: Bool = true
    ) -> AdminTagFieldDraftLogic.CommitOutcome? {
      guard !stringEquals(field.getAttribute(data("readonly")) ?? "", "true") else { return nil }
      let fieldName = field.getAttribute(data("field-name")) ?? ""
      let isRequired = stringEquals(field.getAttribute(data("required")) ?? "", "true")
      guard let listEl = field.querySelector(".admin-tags-list"),
        let inputEl = field.querySelector(".admin-tags-input") as? HTML.HTMLInputElement,
        !inputEl.hasAttribute("disabled")
      else { return nil }

      let outcome = AdminTagFieldDraftLogic.evaluateCommit(
        draft: inputEl.value,
        existingCommittedCount: listEl.querySelectorAll(".admin-tag-chip").count,
        fieldName: fieldName,
        isRequired: isRequired,
        clearWhitespaceDraft: clearWhitespaceDraft
      )

      if let tag = outcome.committedTag {
        let chip = document.createElement("div")
        _ = chip.setAttribute("class", "admin-tag-chip")

        let labelSpan = document.createElement("span")
        _ = labelSpan.setAttribute("class", "admin-tag-label")
        labelSpan.textContent = tag
        chip.appendChild(labelSpan)

        let hiddenInput = document.createElement("input")
        _ = hiddenInput.setAttribute("type", "hidden")
        _ = hiddenInput.setAttribute("name", fieldName)
        _ = hiddenInput.setAttribute("value", tag)
        chip.appendChild(hiddenInput)

        let removeBtn = document.createElement("button")
        _ = removeBtn.setAttribute("type", "button")
        _ = removeBtn.setAttribute("class", "admin-tag-remove")
        _ = removeBtn.setAttribute("aria-label", stringJoin(["Remove ", tag], separator: ""))
        removeBtn.textContent = "−"
        _ = removeBtn.addEventListener(.click) { _ in
          chip.remove()
          AdminFieldHydration.syncTagFieldRequired(in: field)
          field.dispatchEvent(CustomEvent(type: "change", detail: fieldName, bubbles: true))
        }
        chip.appendChild(removeBtn)

        listEl.appendChild(chip)
        AdminFieldHydration.clearTagFieldError(in: field, inputEl: inputEl)
      }

      if outcome.shouldClearDraft {
        inputEl.value = ""
      }

      if isRequired {
        if outcome.requiresInput {
          _ = inputEl.setAttribute("required", "required")
        } else {
          inputEl.removeAttribute("required")
        }
      }

      if let _ = outcome.committedTag, dispatchChange {
        field.dispatchEvent(CustomEvent(type: "change", detail: fieldName, bubbles: true))
      }

      return outcome
    }

    /// Synchronously commits every nonempty trimmed tag draft within `scope` before
    /// submission snapshots are computed, and prevents submission when any required
    /// tag field still has no committed tags (e.g., whitespace-only draft).
    @discardableResult
    internal static func commitAndValidateTagFields(in scope: DOM.Element, event: Event) -> Bool {
      var allValid = true
      for field in scope.querySelectorAll(".admin-tags-field") {
        guard let outcome = commitTagDraft(in: field, clearWhitespaceDraft: true, dispatchChange: false),
          let inputEl = field.querySelector(".admin-tags-input") as? HTML.HTMLInputElement
        else { continue }
        if !outcome.isValidForSubmission {
          allValid = false
          let shouldFocus = !event.defaultPrevented
          event.preventDefault()
          showTagFieldError(in: field, inputEl: inputEl)
          if shouldFocus {
            inputEl.focus()
          }
        } else {
          clearTagFieldError(in: field, inputEl: inputEl)
        }
      }
      return allValid
    }

    private func hydrateTagFields() {
      for field in document.querySelectorAll(".admin-tags-field") {
        guard !stringEquals(field.getAttribute(data("tags-hydrated")) ?? "", "true"),
          !stringEquals(field.getAttribute(data("readonly")) ?? "", "true")
        else { continue }
        field.setAttribute(data("tags-hydrated"), "true")

        let fieldName = field.getAttribute(data("field-name")) ?? ""
        guard let listEl = field.querySelector(".admin-tags-list"),
          let inputEl = field.querySelector(".admin-tags-input") as? HTML.HTMLInputElement,
          let addBtn = field.querySelector(".admin-tag-add")
        else { continue }

        for existingBtn in listEl.querySelectorAll(".admin-tag-remove") {
          _ = existingBtn.addEventListener(.click) { _ in
            if let chip = existingBtn.closest(".admin-tag-chip") {
              chip.remove()
              AdminFieldHydration.syncTagFieldRequired(in: field)
              field.dispatchEvent(CustomEvent(type: "change", detail: fieldName, bubbles: true))
            }
          }
        }

        _ = addBtn.addEventListener(.click) { _ in
          _ = AdminFieldHydration.commitTagDraft(in: field, clearWhitespaceDraft: true)
        }
        _ = inputEl.addEventListener(.keydown) { (event: Event) in
          if stringEquals(event.key, "Enter") {
            event.preventDefault()
            _ = AdminFieldHydration.commitTagDraft(in: field, clearWhitespaceDraft: true)
          }
        }
        _ = inputEl.addEventListener(.input) { _ in
          if !stringIsEmpty(stringTrim(inputEl.value)) {
            AdminFieldHydration.clearTagFieldError(in: field, inputEl: inputEl)
          }
        }

        if let form = field.closest("form"),
          !stringEquals(form.getAttribute(data("tags-submit-bound")) ?? "", "true")
        {
          form.setAttribute(data("tags-submit-bound"), "true")
          _ = form.addEventListener(.submit) { (event: Event) in
            _ = AdminFieldHydration.commitAndValidateTagFields(in: form, event: event)
          }
        }
      }
    }

    private func hydrateSlugFields() {
      for el in document.querySelectorAll("input[data-slug-source-id]") {
        guard let slugInput = el as? HTML.HTMLInputElement,
          !stringEquals(slugInput.getAttribute(data("slug-hydrated")) ?? "", "true")
        else { continue }
        slugInput.setAttribute(data("slug-hydrated"), "true")

        guard stringEquals(slugInput.getAttribute(data("slug-mode")) ?? "", "create"),
          !slugInput.hasAttribute("readonly"),
          !slugInput.hasAttribute("disabled")
        else { continue }

        let sourceID = slugInput.getAttribute(data("slug-source-id")) ?? ""
        guard !stringIsEmpty(sourceID) else { continue }

        _ = slugInput.addEventListener(.input) { _ in
          slugInput.setAttribute(data("slug-manual"), "true")
        }

        let scope = slugInput.closest("form")
        var sourceEl: DOM.Element?
        if let scope {
          for candidate in scope.querySelectorAll("input, textarea") {
            if let candidateID = candidate.getAttribute("id"), stringEquals(candidateID, sourceID) {
              sourceEl = candidate
              break
            }
          }
        }
        if sourceEl == nil {
          sourceEl = document.getElementById(sourceID)
        }
        guard let resolvedSource = sourceEl else { continue }

        _ = resolvedSource.addEventListener(.input) { _ in
          guard !stringEquals(slugInput.getAttribute(data("slug-manual")) ?? "", "true") else { return }
          slugInput.value = AdminSlugGenerator.slugify(resolvedSource.inputValue)
        }
      }
    }

    private func hydrateRequiredSelects() {
      for selectView in document.querySelectorAll(".select-view[data-required='true']") {
        guard !stringEquals(selectView.getAttribute(data("select-required-bound")) ?? "", "true"),
          let handle = selectView.querySelector(".select-handle"),
          let hiddenInput = selectView.querySelector(".select-hidden-input") as? HTML.HTMLInputElement,
          let form = selectView.closest("form")
        else { continue }
        selectView.setAttribute(data("select-required-bound"), "true")

        let handleID = handle.getAttribute("id") ?? "select"
        let errorID = stringJoin([handleID, "-required-error"], separator: "")

        let clearError: @Sendable () -> Void = {
          handle.removeAttribute("aria-invalid")
          selectView.removeAttribute("data-status")
          if let existing = selectView.querySelector(".admin-select-error") {
            existing.remove()
          }
          if let describedBy = handle.getAttribute("aria-describedby") {
            let parts = stringSplit(describedBy, separator: " ").filter {
              !stringIsEmpty($0) && !stringEquals($0, errorID)
            }
            if parts.isEmpty {
              handle.removeAttribute("aria-describedby")
            } else {
              _ = handle.setAttribute("aria-describedby", stringJoin(parts, separator: " "))
            }
          }
        }

        let showError: @Sendable () -> Void = {
          _ = handle.setAttribute("aria-invalid", "true")
          _ = selectView.setAttribute("data-status", "error")
          if selectView.querySelector(".admin-select-error") == nil {
            let errorEl = document.createElement("p")
            _ = errorEl.setAttribute("id", errorID)
            _ = errorEl.setAttribute("class", "admin-select-error")
            _ = errorEl.setAttribute("role", "alert")
            errorEl.textContent = "Select an option."
            selectView.appendChild(errorEl)
          }
          let existing = handle.getAttribute("aria-describedby") ?? ""
          let parts = stringSplit(existing, separator: " ").filter { !stringIsEmpty($0) }
          if !parts.contains(where: { stringEquals($0, errorID) }) {
            var updated = parts
            updated.append(errorID)
            _ = handle.setAttribute("aria-describedby", stringJoin(updated, separator: " "))
          }
        }

        _ = selectView.addEventListener("select-change") { _ in
          if !stringIsEmpty(stringTrim(hiddenInput.value)) {
            clearError()
          }
        }

        _ = form.addEventListener(.submit) { (event: Event) in
          guard !stringEquals(handle.getAttribute("aria-disabled") ?? "", "true") else { return }
          if stringIsEmpty(stringTrim(hiddenInput.value)) {
            let shouldFocus = !event.defaultPrevented
            event.preventDefault()
            showError()
            if shouldFocus {
              handle.focus()
            }
          } else {
            clearError()
          }
        }
      }
    }
  }
#endif
