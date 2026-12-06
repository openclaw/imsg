import Foundation
import SQLite

/// Recognizes a Messages-shaped schema without reading conversation records.
public enum DatabaseReadiness {
  public enum Failure: Error, CustomStringConvertible {
    case absolutePathRequired
    case unavailable

    public var description: String {
      switch self {
      case .absolutePathRequired:
        return "database-check requires an explicit absolute database path"
      case .unavailable: return "Database schema is unreadable or does not match Messages"
      }
    }
  }

  public static func check(path: String) throws {
    guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw Failure.absolutePathRequired }
    do {
      let uri = URL(fileURLWithPath: path).absoluteString
      let database = try Connection(.uri(uri, parameters: [.mode(.readOnly)]), readonly: true)
      database.busyTimeout = 1
      try check(database)
    } catch {
      // SQLite errors can include the input path; keep the diagnostic path-free.
      throw Failure.unavailable
    }
  }

  static func check(_ database: Connection) throws {
    let required: [String: Set<String>] = [
      "message": ["guid", "text", "date", "handle_id", "is_from_me"],
      "chat": ["guid", "chat_identifier"],
      "handle": ["id"],
      "chat_message_join": ["chat_id", "message_id"],
      "chat_handle_join": ["chat_id", "handle_id"],
      "attachment": ["filename", "transfer_name", "mime_type", "total_bytes"],
      "message_attachment_join": ["message_id", "attachment_id"],
    ]
    for (table, columns) in required {
      let type =
        try database.scalar(
          "SELECT type FROM pragma_table_list WHERE schema = 'main' AND name = ? COLLATE NOCASE AND wr = 0",
          table) as? String
      guard type == "table" else { throw Failure.unavailable }
      let actual = Set(
        try database.prepare(
          "SELECT lower(name) FROM pragma_table_info(?, 'main')", table
        ).compactMap { $0[0] as? String })
      guard columns.isSubset(of: actual) else { throw Failure.unavailable }
    }
  }
}
