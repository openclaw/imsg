import Foundation
import SQLite

#if os(Linux)
  import SQLiteSwiftCSQLite
#else
  import SQLite3
#endif

func messageSearchMatches(_ candidate: String, query: String, exact: Bool) -> Bool {
  if exact {
    return candidate.caseInsensitiveCompare(query) == .orderedSame
  }
  return candidate.range(of: query, options: [.caseInsensitive]) != nil
}

func registerMessageSearch(in db: Connection) throws {
  // SQLite.swift's block registration crashes on Linux (upstream #1071).
  // This C callback captures no state and lives with the connection.
  let result = sqlite3_create_function_v2(
    db.handle, "imsg_search_text", 3, SQLITE_UTF8 | SQLITE_DETERMINISTIC, nil,
    { context, _, args in
      guard let args, let candidate = sqlite3_value_text(args[0]),
        let query = sqlite3_value_text(args[1])
      else {
        sqlite3_result_int(context, 0)
        return
      }
      let matches = messageSearchMatches(
        String(cString: candidate), query: String(cString: query),
        exact: sqlite3_value_int(args[2]) != 0)
      sqlite3_result_int(context, matches ? 1 : 0)
    }, nil, nil, nil)
  guard result == SQLITE_OK else {
    throw SQLite.Result.error(
      message: String(cString: sqlite3_errmsg(db.handle)), code: result)
  }
}

extension MessagePageQuery {
  init(store: MessageStore, text: String, exact: Bool) {
    self.fallbackChatID = nil
    self.selection = MessageRowSelection(
      store: store, chatIDColumn: MessageRowSelection.canonicalChatID)
    let reactionFilter =
      store.schema.hasReactionColumns
      ? " AND \(nonReactionPredicate("m.associated_message_type"))"
      : ""
    let editedCandidate = store.schema.hasDateEditedColumn ? " OR m.date_edited > 0" : ""
    let attributedBodyCandidate =
      store.schema.hasAttributedBody
      ? " OR ((IFNULL(m.text, '') = ''\(editedCandidate)) AND m.attributedBody IS NOT NULL)"
      : ""
    let audioCandidate =
      store.schema.hasAudioMessageColumn && store.schema.hasAttachmentUserInfo
      ? " OR m.is_audio_message != 0" : ""
    let predicate =
      "(imsg_search_text(IFNULL(m.text, ''), ?, ?)\(attributedBodyCandidate)\(audioCandidate))"
    self.sql = """
      SELECT \(selection.selectList)
      FROM message m
      LEFT JOIN handle h ON m.handle_id = h.ROWID
      WHERE \(predicate)\(reactionFilter)
      ORDER BY m.date DESC, m.ROWID DESC
      LIMIT ?
      """
    self.bindings = [text, exact ? 1 : 0]
  }
}

extension MessageStore {
  public func searchMessages(query text: String, match: String, limit: Int) throws -> [Message] {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    guard limit > 0 else { return [] }
    let exact = match.lowercased() == "exact"
    let query = MessagePageQuery(store: self, text: trimmed, exact: exact)
    return try newestMessages(query, limit: limit) {
      messageSearchMatches($0, query: trimmed, exact: exact)
    }
  }
}
