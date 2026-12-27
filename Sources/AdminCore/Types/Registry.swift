#if SERVER
  import Foundation

  /// Central registry of ``ModelAdmin`` definitions for the admin console.
  ///
  /// Register models at startup, then resolve them by URL path when routing:
  ///
  /// ```swift
  /// Registry.shared.register(ArticleAdmin())
  /// let admin = Registry.shared.admin(for: "articles")
  /// ```
  public final class Registry: @unchecked Sendable {
    /// Shared process-wide registry.
    public static let shared = Registry()

    private var admins: [String: AnyModelAdmin] = [:]
    private let lock = NSLock()

    private init() {}

    /// Registers a model admin under its ``ModelAdmin/urlPath`` after validating field uniqueness.
    ///
    /// Constructs and validates ``AnyModelAdmin`` before acquiring the registry lock so
    /// ``ModelAdmin`` getters may safely query ``Registry/shared``.
    @discardableResult
    public func register<T: ModelAdmin>(_ admin: T) -> Result<AnyModelAdmin, AdminRegistrationError> {
      let entry: AnyModelAdmin
      do {
        entry = try AnyModelAdmin(validating: admin)
      } catch {
        return .failure(error)
      }
      lock.lock()
      defer { lock.unlock() }
      admins[entry.urlPath] = entry
      return .success(entry)
    }

    /// All registered admins, sorted by plural model name then ``ModelAdmin/urlPath``.
    public func allAdmins() -> [AnyModelAdmin] {
      lock.lock()
      defer { lock.unlock() }
      return Array(admins.values).sorted {
        if $0.modelNamePlural != $1.modelNamePlural {
          return $0.modelNamePlural < $1.modelNamePlural
        }
        return $0.urlPath < $1.urlPath
      }
    }

    /// Looks up an admin by URL path segment.
    public func admin(for urlPath: String) -> AnyModelAdmin? {
      lock.lock()
      defer { lock.unlock() }
      return admins[urlPath]
    }

    /// Returns whether an admin is registered for the given path.
    public func isRegistered(_ urlPath: String) -> Bool {
      lock.lock()
      defer { lock.unlock() }
      return admins[urlPath] != nil
    }

    /// Removes all registrations (intended for tests).
    public func clear() {
      lock.lock()
      defer { lock.unlock() }
      admins.removeAll()
    }
  }
#endif
