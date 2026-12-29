import Foundation
import SQLite
import Testing

@testable import IMsgCore

@Test
func bulkReactionsComeFromOneStateOfTheDatabase() throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let path = folder.appendingPathComponent("chat.db").path
  let messages = try ReactionTestDatabase.makeConnection(path: path)
  try messages.execute("PRAGMA journal_mode = WAL")
  try messages.execute(
    """
    INSERT INTO message(ROWID, handle_id, text, guid, date, is_from_me)
      VALUES (1, 1, 'message', 'guid-1', 1, 0);
    INSERT INTO chat_message_join VALUES (1, 1);
    WITH RECURSIVE ids(n) AS (VALUES(1) UNION ALL SELECT n + 1 FROM ids WHERE n < 501)
    INSERT INTO message(
      ROWID, handle_id, text, guid, associated_message_guid, associated_message_type, date, is_from_me)
    SELECT n + 1000, n + 1000, '', 'reaction-' || n, 'p:0/guid-1', 2000, n, 0 FROM ids;
    INSERT INTO handle(ROWID, id)
      SELECT ROWID, 'person-' || ROWID FROM message WHERE ROWID > 1000;
    """)
  let reader = try Connection(path, readonly: true)
  let store = try MessageStore(connection: reader, path: path)
  let requested = try store.messages(chatID: 1, limit: 1)
  var batches = 0
  reader.trace { sql in
    guard sql.contains("r.ROWID IN") else { return }
    batches += 1
    if batches == 2 { _ = try? messages.run("DELETE FROM message WHERE ROWID IN (1001, 1501)") }
  }
  let reactions = try store.reactions(for: requested)[1]?.map(\.rowID)
  reader.trace(nil)

  #expect(batches == 2)
  #expect(try messages.scalar("SELECT COUNT(*) FROM message WHERE ROWID > 1000") as? Int64 == 499)
  #expect(reactions == Array(1001...1501))
}
