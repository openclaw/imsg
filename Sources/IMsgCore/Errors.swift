import Foundation

public enum IMsgError: LocalizedError, CustomStringConvertible, Sendable {
  case permissionDenied(path: String, underlying: Error)
  case invalidISODate(String)
  case invalidService(String)
  case unsupportedService(String)
  case invalidChatTarget(String)
  case appleScriptFailure(String)
  case typingIndicatorFailed(String)
  case invalidReaction(String)
  case unsupportedReaction(String)
  case chatNotFound(chatID: Int64)

  package static func copiedDatabaseAdvice(path: String) -> String? {
    #if os(macOS)
      if URL(fileURLWithPath: path).standardizedFileURL.path == MessageStore.defaultPath {
        return nil
      }
    #endif
    return """
      Check the --db path and file permissions. If this is a standalone WAL-mode backup, \
      prepare a portable snapshot using https://imsg.sh/linux.html#copy-a-database-from-macos
      """
  }

  public var errorDescription: String? {
    switch self {
    case .permissionDenied(let path, let underlying):
      if let advice = Self.copiedDatabaseAdvice(path: path) {
        return "\(underlying)\n\nCannot open Messages database at \(path) read-only.\n\(advice)"
      }
      return """
        \(underlying)

        ⚠️  Permission Error: Cannot access Messages database

        Check that the Messages database exists at \(path) and the parent process has Full Disk Access.

        To fix:
        1. Open System Settings → Privacy & Security → Full Disk Access
        2. Add your terminal application and any parent launcher (VS Code, Node, gateway, etc.)
        3. Also add the built-in Terminal.app if you normally use another terminal
        4. Toggle stale entries off and on after terminal/Homebrew/app updates
        5. Restart the terminal or parent app, then try again

        Note: This is required because macOS protects the Messages database.
        For more details, see https://imsg.sh/permissions.html
        """
    case .invalidISODate(let value):
      return "Invalid ISO8601 date: \(value)"
    case .invalidService(let value):
      return "Invalid service: \(value)"
    case .unsupportedService(let value):
      return "Unsupported service: \(value)"
    case .invalidChatTarget(let value):
      return "Invalid chat target: \(value)"
    case .appleScriptFailure(let message):
      return "AppleScript failed: \(message)"
    case .typingIndicatorFailed(let message):
      return "Typing indicator failed: \(message)"
    case .invalidReaction(let value):
      return """
        Invalid reaction: \(value)

        Valid reactions: love, like, dislike, laugh, emphasis, question
        """
    case .unsupportedReaction(let message):
      return "Unsupported reaction: \(message)"
    case .chatNotFound(let chatID):
      return "Chat not found: \(chatID)"
    }
  }

  public var description: String {
    errorDescription ?? "Unknown imsg error"
  }
}
