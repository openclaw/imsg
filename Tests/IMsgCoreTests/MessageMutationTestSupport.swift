import Foundation
import SQLite

@testable import IMsgCore

func mutationFixture(path: String? = nil) throws -> MessageStore {
  let db = try path.map { try Connection($0) } ?? Connection(.inMemory)
  if path != nil { try db.execute("PRAGMA journal_mode = WAL") }
  try MessageDatabaseFixture.createSchema(
    db,
    options: .init(
      includeAttributedBody: true, includeReactionColumns: true,
      includeMessageSummaryInfo: true, includeMutationDates: true))
  try db.run(
    "INSERT INTO chat(ROWID, chat_identifier, guid) VALUES (1, 'one', 'chat-one'), (2, 'two', 'chat-two')"
  )
  try db.run("INSERT INTO handle(ROWID, id) VALUES (1, '+15551234567')")
  for rowID in 1...3 {
    try db.run(
      """
      INSERT INTO message(ROWID, handle_id, text, guid, date, is_from_me, service)
      VALUES (?, 1, 'original', ?, 1000000000, 0, 'iMessage')
      """, rowID, "message-\(rowID)")
    try db.run("INSERT INTO chat_message_join VALUES (?, ?)", rowID == 3 ? 2 : 1, rowID)
  }
  return try MessageStore(connection: db, path: path ?? ":memory:")
}

func insertMutationMessage(_ rowID: Int, dateEdited: Int64 = 0, into store: MessageStore) throws {
  try store.withConnection { db in
    try db.run(
      """
      INSERT INTO message(ROWID, handle_id, text, guid, date, is_from_me, service, date_edited)
      VALUES (?, 1, 'new', ?, 4000000000, 0, 'iMessage', ?)
      """, rowID, "message-\(rowID)", dateEdited)
    try db.run("INSERT INTO chat_message_join VALUES (1, ?)", rowID)
  }
}

func collectMutationMessages(
  _ stream: AsyncThrowingStream<Message, Error>, through lastRowID: Int64
) -> Task<[Message], Error> {
  Task {
    var result: [Message] = []
    for try await message in stream {
      result.append(message)
      if message.rowID == lastRowID { break }
    }
    return result
  }
}
