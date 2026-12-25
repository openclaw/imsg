import Foundation
import SQLite
import Testing

@testable import IMsgCore

private enum ReplyContextTestDatabase {
  static func appleEpoch(_ date: Date) -> Int64 {
    let seconds = date.timeIntervalSince1970 - MessageStore.appleEpochOffset
    return Int64(seconds * 1_000_000_000)
  }

  static func makeConnection() throws -> Connection {
    let db = try Connection(.inMemory)
    try db.execute(
      """
      CREATE TABLE message (
        ROWID INTEGER PRIMARY KEY,
        handle_id INTEGER,
        text TEXT,
        guid TEXT,
        associated_message_guid TEXT,
        associated_message_type INTEGER,
        reply_to_guid TEXT,
        thread_originator_guid TEXT,
        thread_originator_part TEXT,
        date INTEGER,
        is_from_me INTEGER,
        service TEXT
      );
      """
    )
    try db.execute("CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT);")
    try db.execute("CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);")
    try db.execute(
      "CREATE TABLE message_attachment_join (message_id INTEGER, attachment_id INTEGER);")
    try db.run("INSERT INTO handle(ROWID, id) VALUES (1, '+123'), (2, '+456')")
    return db
  }

  static func insertMessage(
    _ db: Connection,
    rowID: Int64,
    handleID: Int64,
    text: String,
    guid: String,
    date: Date,
    isFromMe: Bool = false,
    associatedGuid: String? = nil,
    associatedType: Int? = nil,
    replyToGuid: String? = nil,
    threadOriginatorGuid: String? = nil,
    threadOriginatorPart: String? = nil,
    chatID: Int64 = 1
  ) throws {
    let bindings: [Binding?] = [
      rowID,
      handleID,
      text,
      guid,
      associatedGuid,
      associatedType.map { Int64($0) },
      replyToGuid,
      threadOriginatorGuid,
      threadOriginatorPart,
      appleEpoch(date),
      isFromMe ? Int64(1) : Int64(0),
    ]
    try db.run(
      """
      INSERT INTO message(
        ROWID, handle_id, text, guid,
        associated_message_guid, associated_message_type, reply_to_guid, thread_originator_guid,
        thread_originator_part,
        date, is_from_me, service
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'iMessage')
      """,
      bindings
    )
    try db.run(
      "INSERT INTO chat_message_join(chat_id, message_id) VALUES (?, ?)", chatID, rowID)
  }
}

@Test
func messagesEnrichesThreaderReplyParent() throws {
  let db = try ReplyContextTestDatabase.makeConnection()
  let now = Date()
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 1,
    handleID: 1,
    text: "Should I lead with calendar, family, or email?",
    guid: "parent-guid",
    date: now.addingTimeInterval(-60)
  )
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 2,
    handleID: 2,
    text: "Calendar",
    guid: "reply-guid",
    date: now,
    threadOriginatorGuid: "parent-guid",
    threadOriginatorPart: "0:0:47"
  )

  let store = try MessageStore(connection: db, path: ":memory:")
  let messages = try store.messages(chatID: 1, limit: 10)
  let reply = try #require(messages.first { $0.rowID == 2 })

  #expect(reply.threadOriginatorGUID == "parent-guid")
  #expect(reply.threadOriginatorPart == "0:0:47")
  #expect(reply.replyToText == "Should I lead with calendar, family, or email?")
  #expect(reply.replyToSender == "+123")
}

@Test
func messagesAfterEnrichesAssociatedReplyParent() throws {
  let db = try ReplyContextTestDatabase.makeConnection()
  let now = Date()
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 1,
    handleID: 1,
    text: "Original photo caption",
    guid: "parent-guid",
    date: now.addingTimeInterval(-60)
  )
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 2,
    handleID: 2,
    text: "Cool",
    guid: "reply-guid",
    date: now,
    associatedGuid: "p:0/parent-guid",
    associatedType: 1
  )

  let store = try MessageStore(connection: db, path: ":memory:")
  let messages = try store.messagesAfter(afterRowID: 0, chatID: 1, limit: 10)
  let reply = try #require(messages.first { $0.rowID == 2 })

  #expect(reply.replyToGUID == "parent-guid")
  #expect(reply.replyToText == "Original photo caption")
  #expect(reply.replyToSender == "+123")
}

@Test
func rawReplyToGUIDAloneIsNotAReply() throws {
  let db = try ReplyContextTestDatabase.makeConnection()
  let now = Date()
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 1,
    handleID: 1,
    text: "Previous message",
    guid: "previous-guid",
    date: now.addingTimeInterval(-60)
  )
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 2,
    handleID: 2,
    text: "Ordinary message",
    guid: "ordinary-guid",
    date: now,
    replyToGuid: "previous-guid"
  )

  let store = try MessageStore(connection: db, path: ":memory:")
  let messages = try store.messagesAfter(afterRowID: 0, chatID: 1, limit: 10)
  let message = try #require(messages.first { $0.rowID == 2 })

  #expect(message.replyToGUID == nil)
  #expect(message.threadOriginatorGUID == nil)
  #expect(message.replyToText == nil)
  #expect(message.replyToSender == nil)
}

@Test
func threadedReplyIgnoresRawReplyToPreviousRow() throws {
  let db = try ReplyContextTestDatabase.makeConnection()
  let now = Date()
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 1,
    handleID: 1,
    text: "Thread parent",
    guid: "thread-parent",
    date: now.addingTimeInterval(-90)
  )
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 2,
    handleID: 2,
    text: "Previous message",
    guid: "previous-guid",
    date: now.addingTimeInterval(-60)
  )
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 3,
    handleID: 2,
    text: "Reply",
    guid: "reply-guid",
    date: now,
    replyToGuid: "previous-guid",
    threadOriginatorGuid: "thread-parent"
  )

  let store = try MessageStore(connection: db, path: ":memory:")
  let messages = try store.messagesAfter(afterRowID: 0, chatID: 1, limit: 10)
  let reply = try #require(messages.first { $0.rowID == 3 })

  #expect(reply.replyToGUID == "thread-parent")
  #expect(reply.threadOriginatorGUID == "thread-parent")
  #expect(reply.replyToText == "Thread parent")
  #expect(reply.replyToSender == "+123")
}

@Test
func threadOriginatorWinsWhenBothReplyReferencesExist() throws {
  let db = try ReplyContextTestDatabase.makeConnection()
  let now = Date()
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 1,
    handleID: 1,
    text: "Associated parent",
    guid: "associated-parent",
    date: now.addingTimeInterval(-90)
  )
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 2,
    handleID: 2,
    text: "Thread parent",
    guid: "thread-parent",
    date: now.addingTimeInterval(-60)
  )
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 3,
    handleID: 2,
    text: "Reply",
    guid: "reply-guid",
    date: now,
    associatedGuid: "p:0/associated-parent",
    associatedType: 1,
    threadOriginatorGuid: "thread-parent"
  )

  let store = try MessageStore(connection: db, path: ":memory:")
  let messages = try store.messagesAfter(afterRowID: 0, chatID: 1, limit: 10)
  let reply = try #require(messages.first { $0.rowID == 3 })

  #expect(reply.replyToGUID == "thread-parent")
  #expect(reply.threadOriginatorGUID == "thread-parent")
  #expect(reply.replyToText == "Thread parent")
  #expect(reply.replyToSender == "+456")
}

@Test
func reactionsDoNotProduceReplyContext() throws {
  let db = try ReplyContextTestDatabase.makeConnection()
  let now = Date()
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 1,
    handleID: 1,
    text: "Original message",
    guid: "parent-guid",
    date: now.addingTimeInterval(-60)
  )
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 2,
    handleID: 2,
    text: "",
    guid: "reaction-guid",
    date: now,
    associatedGuid: "p:0/parent-guid",
    associatedType: 2000,
    replyToGuid: "parent-guid",
    threadOriginatorGuid: "parent-guid",
    threadOriginatorPart: "0:0:16"
  )

  let store = try MessageStore(connection: db, path: ":memory:")
  let allMessages = try store.messagesAfter(
    afterRowID: 0, chatID: 1, limit: 10, includeReactions: true)
  let reaction = try #require(allMessages.first { $0.rowID == 2 })

  #expect(reaction.isReaction)
  #expect(reaction.replyToGUID == nil)
  #expect(reaction.threadOriginatorGUID == nil)
  #expect(reaction.threadOriginatorPart == nil)
  #expect(reaction.replyToText == nil)
  #expect(reaction.replyToSender == nil)
}

@Test
func replyParentMissingFromChatDbLeavesContextNil() throws {
  let db = try ReplyContextTestDatabase.makeConnection()
  let now = Date()
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 1,
    handleID: 2,
    text: "Calendar",
    guid: "reply-guid",
    date: now,
    threadOriginatorGuid: "missing-parent-guid"
  )

  let store = try MessageStore(connection: db, path: ":memory:")
  let messages = try store.messages(chatID: 1, limit: 10)
  let reply = try #require(messages.first { $0.rowID == 1 })

  #expect(reply.threadOriginatorGUID == "missing-parent-guid")
  #expect(reply.replyToText == nil)
  #expect(reply.replyToSender == nil)
}

@Test
func multipleRepliesShareCachedParent() throws {
  let db = try ReplyContextTestDatabase.makeConnection()
  let now = Date()
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 1,
    handleID: 1,
    text: "Parent message body",
    guid: "parent-guid",
    date: now.addingTimeInterval(-300)
  )
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 2,
    handleID: 2,
    text: "Reply A",
    guid: "reply-a",
    date: now.addingTimeInterval(-200),
    threadOriginatorGuid: "parent-guid"
  )
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 3,
    handleID: 2,
    text: "Reply B",
    guid: "reply-b",
    date: now.addingTimeInterval(-100),
    threadOriginatorGuid: "parent-guid"
  )

  let store = try MessageStore(connection: db, path: ":memory:")
  let messages = try store.messages(chatID: 1, limit: 10)
  let replyA = try #require(messages.first { $0.rowID == 2 })
  let replyB = try #require(messages.first { $0.rowID == 3 })

  #expect(replyA.replyToText == "Parent message body")
  #expect(replyA.replyToSender == "+123")
  #expect(replyB.replyToText == "Parent message body")
  #expect(replyB.replyToSender == "+123")
}

@Test(arguments: [false, true])
func replyParentCacheReusesHitsAndMisses(missingHandleTable: Bool) throws {
  let db = try ReplyContextTestDatabase.makeConnection()
  let store = try MessageStore(connection: db, path: ":memory:")
  var cache: ReplyParentCache = [:]
  if missingHandleTable { try db.execute("ALTER TABLE handle RENAME TO saved_handle") }
  let miss = store.enrichedReplyContext(
    db, replyToGUID: nil, threadOriginatorGUID: "thread-parent", cache: &cache)
  #expect(miss == nil)
  if missingHandleTable { try db.execute("ALTER TABLE saved_handle RENAME TO handle") }

  let now = Date()
  try ReplyContextTestDatabase.insertMessage(
    db, rowID: 1, handleID: 1, text: "Thread parent", guid: "thread-parent", date: now)
  try ReplyContextTestDatabase.insertMessage(
    db, rowID: 2, handleID: 2, text: "Fallback", guid: "reply-parent", date: now)

  var parentReads = 0
  db.trace { sql in
    if sql.contains("WHERE m.guid =") { parentReads += 1 }
  }
  defer { db.trace(nil) }
  for _ in 0..<2 {
    let fallback = store.enrichedReplyContext(
      db, replyToGUID: "reply-parent", threadOriginatorGUID: "thread-parent", cache: &cache)
    #expect(fallback?.text == "Fallback")
    #expect(fallback?.sender == "+456")
  }
  #expect(parentReads == 1)

  var freshCache: ReplyParentCache = [:]
  let parent = store.enrichedReplyContext(
    db, replyToGUID: "reply-parent", threadOriginatorGUID: "thread-parent", cache: &freshCache)
  #expect(parent?.text == "Thread parent")
  #expect(parent?.sender == "+123")
  #expect(parentReads == 2)
}

@Test
func nonReplyMessagesLeaveContextNil() throws {
  let db = try ReplyContextTestDatabase.makeConnection()
  let now = Date()
  try ReplyContextTestDatabase.insertMessage(
    db,
    rowID: 1,
    handleID: 1,
    text: "Just a regular message",
    guid: "guid-1",
    date: now
  )

  let store = try MessageStore(connection: db, path: ":memory:")
  let messages = try store.messages(chatID: 1, limit: 10)
  let message = try #require(messages.first)

  #expect(message.replyToGUID == nil)
  #expect(message.threadOriginatorGUID == nil)
  #expect(message.replyToText == nil)
  #expect(message.replyToSender == nil)
}
