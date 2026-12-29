import Foundation
import SQLite
import SQLite3
import Testing

@testable import IMsgCore

@Test
func listChatsReturnsChat() throws {
  let store = try TestDatabase.makeStore()
  let chats = try store.listChats(limit: 5)
  #expect(chats.count == 1)
  #expect(chats.first?.identifier == "+123")
  #expect(chats.first?.accountID == "iMessage;+;me@icloud.com")
  #expect(chats.first?.accountLogin == "me@icloud.com")
  #expect(chats.first?.lastAddressedHandle == "+15551234567")
}

@Test
func listChatsUsesChatMessageJoinDateWithoutMessageJoinWhenAvailable() throws {
  let db = try Connection(.inMemory)
  try db.execute(
    """
    CREATE TABLE chat (
      ROWID INTEGER PRIMARY KEY,
      chat_identifier TEXT,
      guid TEXT,
      display_name TEXT,
      service_name TEXT
    );
    """
  )
  try db.execute(
    """
    CREATE TABLE chat_message_join (
      chat_id INTEGER,
      message_id INTEGER,
      message_date INTEGER
    );
    """
  )
  try db.run(
    """
    INSERT INTO chat(ROWID, chat_identifier, guid, display_name, service_name)
    VALUES
      (1, '+111', 'iMessage;-;+111', 'Old Chat', 'iMessage'),
      (2, '+222', 'iMessage;-;+222', 'New Chat', 'iMessage')
    """
  )
  try db.run(
    """
    INSERT INTO chat_message_join(chat_id, message_id, message_date)
    VALUES
      (1, 100, ?),
      (2, 200, ?)
    """,
    TestDatabase.appleEpoch(Date(timeIntervalSince1970: 100)),
    TestDatabase.appleEpoch(Date(timeIntervalSince1970: 200))
  )

  let store = try MessageStore(connection: db, path: ":memory:")
  let chats = try store.listChats(limit: 1)
  #expect(chats.count == 1)
  #expect(chats.first?.identifier == "+222")
  #expect(chats.first?.accountID == nil)
  #expect(chats.first?.accountLogin == nil)
  #expect(chats.first?.lastAddressedHandle == nil)
}

@Test(arguments: [false, true])
func chatNamesFallBackForEmptyAndNullDisplayNames(hasJoinDate: Bool) throws {
  let db = try Connection(.inMemory)
  try db.execute(
    """
    CREATE TABLE chat (
      ROWID INTEGER PRIMARY KEY, chat_identifier TEXT, guid TEXT,
      display_name TEXT, service_name TEXT
    );
    CREATE TABLE message (ROWID INTEGER PRIMARY KEY, date INTEGER);
    CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);
    INSERT INTO chat VALUES
      (1, 'empty@example.invalid', 'iMessage;-;empty@example.invalid', '', 'iMessage'),
      (2, 'null@example.invalid', 'iMessage;-;null@example.invalid', NULL, 'iMessage'),
      (3, 'chat123', 'iMessage;+;chat123', 'Study Group', 'iMessage');
    INSERT INTO message VALUES (1, 100), (2, 200), (3, 300);
    INSERT INTO chat_message_join VALUES (1, 1), (2, 2), (3, 3);
    """
  )
  if hasJoinDate {
    try db.execute(
      """
      ALTER TABLE chat_message_join ADD COLUMN message_date INTEGER;
      UPDATE chat_message_join SET message_date = message_id * 100;
      """
    )
  }

  let store = try MessageStore(connection: db, path: ":memory:")
  let chats = try store.listChats(limit: 3)
  #expect(chats.map(\.name) == ["Study Group", "null@example.invalid", "empty@example.invalid"])
  for chat in chats {
    let info = try #require(try store.chatInfo(chatID: chat.id))
    #expect(info.name == (chat.id == 1 ? "" : chat.name))
  }
}

@Test
func listChatsReadsOnlyTheNewestMessageOfEachChat() throws {
  let db = try Connection(.inMemory)
  try db.execute(
    """
    CREATE TABLE chat (
      ROWID INTEGER PRIMARY KEY, chat_identifier TEXT, guid TEXT,
      display_name TEXT, service_name TEXT
    );
    CREATE TABLE chat_message_join (
      chat_id INTEGER, message_id INTEGER, message_date INTEGER, PRIMARY KEY (chat_id, message_id)
    );
    CREATE INDEX chat_message_join_idx_message_date_id_chat_id
      ON chat_message_join(chat_id, message_date, message_id);
    INSERT INTO chat(ROWID, chat_identifier, service_name) VALUES
      (1, 'oldest', 'iMessage'), (2, 'tied-first', 'iMessage'), (3, 'tied-second', 'iMessage'),
      (4, 'undated', 'iMessage'), (5, 'without messages', 'iMessage'), (6, 'newest', 'iMessage');
    WITH RECURSIVE ids(n) AS (VALUES(1) UNION ALL SELECT n + 1 FROM ids WHERE n < 50000)
    INSERT INTO chat_message_join SELECT 1, n, n FROM ids;
    INSERT INTO chat_message_join VALUES
      (2, 60001, 60000), (3, 60002, 60000), (4, 60003, NULL), (6, 60004, 70000), (6, 60005, 10);
    """
  )
  let store = try MessageStore(connection: db, path: ":memory:")

  var chats: [Chat] = []
  let steps = try stepsTaken(by: db) { chats = try store.listChats(limit: 10) }

  #expect(
    chats.map(\.identifier) == ["newest", "tied-second", "tied-first", "oldest", "undated"])
  #expect(steps < 10_000)
}

@Test(arguments: [
  "",
  "CREATE INDEX by_date ON chat_message_join(message_date, chat_id);",
  "CREATE INDEX some_chats ON chat_message_join(chat_id, message_date) WHERE chat_id > 150;",
])
func listChatsReadsEachMessageOnceWithoutAnIndexOnChatAndDate(index: String) throws {
  let db = try Connection(.inMemory)
  try db.execute(
    """
    CREATE TABLE chat (
      ROWID INTEGER PRIMARY KEY, chat_identifier TEXT, guid TEXT,
      display_name TEXT, service_name TEXT
    );
    CREATE TABLE message (ROWID INTEGER PRIMARY KEY, is_from_me INTEGER, is_read INTEGER);
    CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER, message_date INTEGER);
    \(index)
    WITH RECURSIVE ids(n) AS (VALUES(1) UNION ALL SELECT n + 1 FROM ids WHERE n < 300)
    INSERT INTO chat(ROWID, chat_identifier, service_name) SELECT n, 'chat-' || n, 'iMessage' FROM ids;
    WITH RECURSIVE ids(n) AS (VALUES(1) UNION ALL SELECT n + 1 FROM ids WHERE n < 30000)
    INSERT INTO chat_message_join SELECT n % 300 + 1, n, n FROM ids;
    """
  )
  let store = try MessageStore(connection: db, path: ":memory:")

  var chats: [Chat] = []
  let steps = try stepsTaken(by: db) { chats = try store.listChats(limit: 3) }

  #expect(chats.map(\.identifier) == ["chat-1", "chat-300", "chat-299"])
  #expect(steps < 5_000_000)
}

private func stepsTaken(by db: Connection, during work: () throws -> Void) rethrows -> Int {
  let thousands = UnsafeMutablePointer<Int>.allocate(capacity: 1)
  thousands.initialize(to: 0)
  defer { thousands.deallocate() }
  sqlite3_progress_handler(
    db.handle, 1000,
    { context in
      context?.assumingMemoryBound(to: Int.self).pointee += 1
      return 0
    }, thousands)
  defer { sqlite3_progress_handler(db.handle, 0, nil, nil) }
  try work()
  return thousands.pointee * 1000
}
