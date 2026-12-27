#if SERVER
  import Foundation

  /// Runtime configuration for AdminCore (base URL path for all admin routes).
  ///
  /// Set ``shared`` early in application startup before rendering any admin views:
  ///
  /// ```swift
  /// Configuration.shared = Configuration(baseRoute: "/admin")
  /// ```
  public struct Configuration: Sendable {
    /// URL path prefix for the admin console (no trailing slash). Default: `"/admin-console"`.
    public var baseRoute: String

    /// Creates a configuration.
    /// - Parameter baseRoute: Root path for admin routes (e.g. `"/admin-console"`).
    public init(baseRoute: String = "/admin-console") {
      self.baseRoute = baseRoute
    }

    /// Whether `baseRoute` is blank after trimming ASCII whitespace.
    public var isEmpty: Bool {
      baseRoute.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Normalized dashboard root route (strips redundant trailing slashes, keeps `"/"`, returns `""` when blank).
    public var dashboardRoute: String {
      let trimmed = baseRoute.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return "" }
      var normalized = trimmed
      while normalized.count > 1 && normalized.hasSuffix("/") {
        normalized.removeLast()
      }
      return normalized
    }

    /// Builds a route beneath `baseRoute`, or `""` when `baseRoute` is empty.
    public func route(_ suffix: String) -> String {
      let trimmed = baseRoute.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return "" }
      var prefix = trimmed
      while !prefix.isEmpty && prefix.hasSuffix("/") {
        prefix.removeLast()
      }
      let path = suffix.hasPrefix("/") ? suffix : "/\(suffix)"
      return "\(prefix)\(path)"
    }

    /// Process-wide configuration used by AdminCore views and links.
    public nonisolated(unsafe) static var shared = Configuration()
  }
#endif
