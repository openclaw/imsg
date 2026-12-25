import Foundation
import SQLite

typealias ReplyParent = (text: String, sender: String)

typealias ReplyParentCache = [String: ReplyParent?]

extension MessageStore {
  func resolveReplyParent(_ db: Connection, guid: String) throws -> ReplyParent? {
    guard !guid.isEmpty else { return nil }
    let selection = MessageRowSelection(store: self)
    let sql = """
      SELECT \(selection.selectList)
      FROM message m
      LEFT JOIN handle h ON m.handle_id = h.ROWID
      WHERE m.guid = ?
      LIMIT 1
      """
    let rows = try db.prepareRowIterator(sql, bindings: [guid])
    guard let row = try rows.failableNext() else { return nil }
    let decoded = try decodeMessageRow(row, columns: selection.columns, fallbackChatID: nil)
    return (text: decoded.text, sender: decoded.sender)
  }

  /// The caption text of a native poll: the earliest message whose
  /// `reply_to_guid` targets the poll. Native poll comments (the "comment or
  /// Send" field) carry the question in a separate reply message because the
  /// poll balloon has no title, so this is how the question reaches us when the
  /// poll's own `item.title` is empty. Decoded via `decodeMessageRow` for the
  /// same attributedBody fallback as everywhere else.
  func pollCommentText(_ db: Connection, pollGUID: String) throws -> String? {
    guard !pollGUID.isEmpty else { return nil }
    guard schema.hasReplyToGUIDColumn else { return nil }
    let selection = MessageRowSelection(store: self)
    var conditions = ["(m.reply_to_guid = ? OR m.reply_to_guid LIKE '%/' || ?)"]
    if schema.hasReactionColumns {
      conditions.append("(m.associated_message_type IS NULL OR m.associated_message_type = 0)")
    }
    if schema.hasThreadOriginatorGUIDColumn {
      conditions.append("m.thread_originator_guid IS NULL")
    }
    let sql = """
      SELECT \(selection.selectList)
      FROM message m
      LEFT JOIN handle h ON m.handle_id = h.ROWID
      WHERE \(conditions.joined(separator: " AND "))
      ORDER BY m.date ASC, m.ROWID ASC
      LIMIT 1
      """
    let rows = try db.prepareRowIterator(sql, bindings: [pollGUID, pollGUID])
    guard let row = try rows.failableNext() else { return nil }
    let decoded = try decodeMessageRow(row, columns: selection.columns, fallbackChatID: nil)
    let text = decoded.text.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }

  func enrichedReplyContext(
    _ db: Connection,
    replyToGUID: String?,
    threadOriginatorGUID: String?,
    cache: inout ReplyParentCache
  ) -> ReplyParent? {
    for candidate in [threadOriginatorGUID, replyToGUID] {
      guard let guid = candidate, !guid.isEmpty else { continue }
      if let cached = cache[guid] {
        if let parent = cached { return parent }
        continue
      }
      let result = try? resolveReplyParent(db, guid: guid)
      cache[guid] = result
      if let result { return result }
    }
    return nil
  }
}
