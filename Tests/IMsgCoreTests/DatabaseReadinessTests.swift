import Foundation
import SQLite
import SQLite3
import Testing

@testable import IMsgCore

private func readinessSchema(_ database: Connection) throws {
  try database.execute(
    """
    CREATE TABLE message (guid TEXT, text TEXT, date INTEGER, handle_id INTEGER, is_from_me INTEGER);
    CREATE TABLE chat (guid TEXT, chat_identifier TEXT);
    CREATE TABLE handle (id TEXT);
    CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);
    CREATE TABLE chat_handle_join (chat_id INTEGER, handle_id INTEGER);
    CREATE TABLE attachment (filename TEXT, transfer_name TEXT, mime_type TEXT, total_bytes INTEGER);
    CREATE TABLE message_attachment_join (message_id INTEGER, attachment_id INTEGER);
    """)
}

@Test
func databaseReadinessReadsSchemaWithoutReadingConversationRows() throws {
  let database = try Connection(.inMemory)
  try readinessSchema(database)
  try database.execute("INSERT INTO message VALUES ('fixture', 'private fixture text', 1, 1, 0)")
  sqlite3_set_authorizer(
    database.handle,
    { _, action, table, _, _, _ in
      guard action == SQLITE_READ, let table else { return SQLITE_OK }
      let name = String(cString: table)
      return [
        "message", "chat", "handle", "chat_message_join", "chat_handle_join", "attachment",
        "message_attachment_join",
      ]
      .contains(name) ? SQLITE_DENY : SQLITE_OK
    }, nil)
  defer { sqlite3_set_authorizer(database.handle, nil, nil) }
  try DatabaseReadiness.check(database)
  #expect(throws: (any Error).self) { try database.scalar("SELECT text FROM message") }
}

@Test(arguments: ["view", "virtual", "missing-column", "unrelated"])
func databaseReadinessRejectsNonMessagesSchemas(kind: String) throws {
  let database = try Connection(.inMemory)
  if kind != "unrelated" {
    try readinessSchema(database)
    try database.execute("DROP TABLE message")
    switch kind {
    case "view":
      try database.execute(
        "CREATE VIEW message AS SELECT '' AS guid, '' AS text, 0 AS date, 0 AS handle_id, 0 AS is_from_me"
      )
    case "virtual":
      try database.execute(
        "CREATE VIRTUAL TABLE message USING fts5(guid, text, date, handle_id, is_from_me)")
    default:
      try database.execute("CREATE TABLE message (text TEXT)")
    }
  }
  #expect(throws: DatabaseReadiness.Failure.unavailable) { try DatabaseReadiness.check(database) }
}

@Test
func databaseReadinessSeesCommittedWALSchemaAndKeepsContentsUnchanged() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let path = directory.appendingPathComponent("fixture.db").path
  let writer = try Connection(path)
  try writer.execute("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0")
  try readinessSchema(writer)
  let paths = [path, path + "-wal"]
  let before = try paths.map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
  try DatabaseReadiness.check(path: path)
  #expect(try paths.map { try Data(contentsOf: URL(fileURLWithPath: $0)) } == before)
  withExtendedLifetime(writer) {}
}

@Test
func databaseReadinessFailuresDoNotExposePathsOrCreateFiles() throws {
  let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
  do {
    try DatabaseReadiness.check(path: path)
    Issue.record("Missing database must fail")
  } catch {
    #expect(!String(describing: error).contains(path))
  }
  #expect(!FileManager.default.fileExists(atPath: path))
  #expect(throws: DatabaseReadiness.Failure.absolutePathRequired) {
    try DatabaseReadiness.check(path: "relative.db")
  }
  try Data("not a SQLite database".utf8).write(to: URL(fileURLWithPath: path))
  defer { try? FileManager.default.removeItem(atPath: path) }
  #expect(throws: DatabaseReadiness.Failure.unavailable) {
    try DatabaseReadiness.check(path: path)
  }
}
