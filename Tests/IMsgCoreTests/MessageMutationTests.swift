import Foundation
import SQLite
import Testing

@testable import IMsgCore

private func mutationFixture() throws -> MessageStore {
  let db = try Connection(.inMemory)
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
  return try MessageStore(connection: db, path: ":memory:")
}

@Test
func historyUsesEditedAttributedBodyAndClearsUnsentContent() throws {
  let store = try mutationFixture()
  try store.withConnection { db in
    try db.run(
      "UPDATE message SET attributedBody = ?, date_edited = 2000000000 WHERE ROWID = 1",
      Blob(bytes: Array(archivedAttributedBody("corrected"))))
    try db.run("UPDATE message SET date_retracted = 3000000000 WHERE ROWID = 2")
  }
  let messages = try store.messages(chatID: 1, limit: 10)
  let edited = try #require(messages.first { $0.rowID == 1 })
  #expect(edited.text == "corrected")
  #expect(
    try store.searchMessages(query: "corrected", match: "exact", limit: 10).map(\.rowID) == [1])
  #expect(edited.editedAt == Date(timeIntervalSince1970: MessageStore.appleEpochOffset + 2))
  #expect(edited.unsentAt == nil)
  #expect(edited.mutationEvent == nil)
  let unsent = try #require(messages.first { $0.rowID == 2 })
  #expect(unsent.text.isEmpty)
  #expect(unsent.unsentAt == Date(timeIntervalSince1970: MessageStore.appleEpochOffset + 3))
  #expect(unsent.mutationEvent == nil)
}

@Test
func mutationMetadataIsOptionalOnOlderDatabases() throws {
  let store = try TestDatabase.makeStore()
  #expect(try store.mutationStamps(chatID: nil).isEmpty)
  for message in try store.messages(chatID: 1, limit: 10) {
    #expect(message.editedAt == nil)
    #expect(message.unsentAt == nil)
    #expect(message.mutationEvent == nil)
  }
}

@Test(.timeLimit(.minutes(1)))
func watcherReportsEditsAndUnsendsOnceWithoutAdvancingRowCursor() async throws {
  let store = try mutationFixture()
  try store.withConnection { db in
    try db.run("UPDATE message SET date_edited = 9000000000 WHERE ROWID = 1")
  }
  let polls = WatcherPollController()
  defer { polls.releaseAll() }
  let stream = MessageWatcher(store: store, didPoll: polls.didPoll).stream(
    chatID: 1,
    configuration: .init(debounceInterval: 0, fallbackPollInterval: 0.01, batchLimit: 1))
  let collector = Task { () throws -> [Message] in
    var result: [Message] = []
    for try await message in stream {
      result.append(message)
      if result.count == 3 { break }
    }
    return result
  }
  defer { collector.cancel() }
  await polls.waitForPoll(1)
  let paused = polls.pauseNextPoll()
  await polls.waitUntilPaused(paused)
  try store.withConnection { db in
    try db.run("UPDATE message SET date_edited = 2000000000, text = 'edited' WHERE ROWID IN (1, 3)")
    try db.run("UPDATE message SET date_retracted = 2000000000 WHERE ROWID = 2")
  }
  polls.release(paused)
  await polls.waitForPoll(paused + 4)
  try store.withConnection { db in
    try db.run(
      """
      INSERT INTO message(ROWID, handle_id, text, guid, date, is_from_me, service, date_edited)
      VALUES (4, 1, 'new current content', 'message-4', 4000000000, 0, 'iMessage', 5000000000)
      """)
    try db.run("INSERT INTO chat_message_join VALUES (1, 4)")
  }
  let result = try await collector.value
  #expect(result.map(\.rowID) == [1, 2, 4])
  #expect(result.map(\.mutationEvent) == [.edited, .unsent, nil])
  #expect(result[0].text == "edited")
  #expect(result[1].text.isEmpty)
  #expect(result[2].text == "new current content")
}

@Test(.timeLimit(.minutes(1)))
func mutationWaitsForChatMembershipBeforeEmittingEdit() async throws {
  let store = try mutationFixture()
  let polls = WatcherPollController()
  defer { polls.releaseAll() }
  let baseline = polls.pauseNextPoll()
  let stream = MessageWatcher(store: store, didPoll: polls.didPoll).stream(
    chatID: nil, configuration: .init(debounceInterval: 0, fallbackPollInterval: 0.01))
  await polls.waitUntilPaused(baseline)

  try store.withConnection { db in
    try db.run("DELETE FROM chat_message_join WHERE message_id = 1")
    try db.run("UPDATE message SET date_edited = 2000000000 WHERE ROWID = 1")
  }
  let unjoined = polls.pauseNextPoll()
  polls.release(baseline)
  await polls.waitUntilPaused(unjoined)

  try store.withConnection { db in
    try db.run("INSERT INTO chat_message_join VALUES (2, 1)")
    try db.run("UPDATE message SET date_edited = 2000000000 WHERE ROWID = 2")
  }
  polls.release(unjoined)

  var messages: [Message] = []
  for try await message in stream {
    messages.append(message)
    if message.rowID == 2 { break }
  }
  #expect(messages.map(\.rowID) == [1, 2])
  #expect(messages.map(\.chatID) == [2, 1])
  #expect(messages.map(\.mutationEvent) == [.edited, .edited])
}

@Test
func mutationLookupPreservesSecondaryChatMembership() throws {
  let store = try mutationFixture()
  try store.withConnection { db in
    try db.run("INSERT INTO chat_message_join VALUES (2, 1)")
    try db.run("UPDATE message SET date_edited = 2000000000 WHERE ROWID = 1")
  }
  #expect(try store.mutationMessage(rowID: 1, chatID: 2)?.0.chatID == 2)
  #expect(try store.mutationStamps(chatID: 2)[1]?.edited == 2_000_000_000)
}

@Test(.timeLimit(.minutes(1)))
func mutationOverflowPreservesTheCreationResumeCursor() async throws {
  let store = try mutationFixture()
  let polls = WatcherPollController()
  defer { polls.releaseAll() }
  let baseline = polls.pauseNextPoll()
  let stream = MessageWatcher(store: store, didPoll: polls.didPoll).stream(
    chatID: 1,
    configuration: .init(debounceInterval: 0, fallbackPollInterval: 0.01, bufferLimit: 1))
  await polls.waitUntilPaused(baseline)
  try store.withConnection { db in
    try db.run("UPDATE message SET date_edited = 2000000000 WHERE ROWID IN (1, 2)")
  }
  polls.release(baseline)
  await polls.waitForPoll(baseline + 1)
  let result = await drainWatcher(stream)
  #expect(result.messages.map(\.rowID) == [1])
  let error = try #require(result.error as? MessageWatcherOverflowError)
  #expect(error.resumeAfterRowID == 3)
}

@Test(.timeLimit(.minutes(1)))
func mutationBatchesDoNotReplayNewlyInsertedEditedRows() async throws {
  let store = try mutationFixture()
  let polls = WatcherPollController()
  defer { polls.releaseAll() }
  let baseline = polls.pauseNextPoll()
  let stream = MessageWatcher(store: store, didPoll: polls.didPoll).stream(
    chatID: 1, configuration: .init(debounceInterval: 0, fallbackPollInterval: 0.01, batchLimit: 1))
  await polls.waitUntilPaused(baseline)
  let collector = Task { () throws -> [Message] in
    var result: [Message] = []
    for try await message in stream {
      result.append(message)
      if message.rowID == 5 { break }
    }
    return result
  }
  defer { collector.cancel() }
  try store.withConnection { db in
    try db.run("UPDATE message SET date_edited = 2000000000 WHERE ROWID IN (1, 2)")
    try db.run(
      """
      INSERT INTO message(ROWID, handle_id, text, guid, date, is_from_me, service, date_edited)
      VALUES (4, 1, 'already edited', 'message-4', 4000000000, 0, 'iMessage', 5000000000)
      """)
    try db.run("INSERT INTO chat_message_join VALUES (1, 4)")
  }
  polls.release(baseline)
  await polls.waitForPoll(baseline + 6)
  try store.withConnection { db in
    try db.run(
      """
      INSERT INTO message(ROWID, handle_id, text, guid, date, is_from_me, service)
      VALUES (5, 1, 'done', 'message-5', 6000000000, 0, 'iMessage')
      """)
    try db.run("INSERT INTO chat_message_join VALUES (1, 5)")
  }
  let result = try await collector.value
  #expect(result.map(\.rowID) == [1, 4, 2, 5])
  #expect(result.map(\.mutationEvent) == [.edited, nil, .edited, nil])
}

@Test
func messageMutationMetadataPreservesInitializerFunctionReferences() {
  let grouped = Message.init(
    rowID:chatID:sender:text:date:isFromMe:service:handleID:attachmentsCount:guid:routing:
    balloonBundleID:urlPreview:reaction:poll:isRead:dateRead:)
  let flat = Message.init(
    rowID:chatID:sender:text:date:isFromMe:service:handleID:attachmentsCount:guid:replyToGUID:
    threadOriginatorGUID:threadOriginatorPart:destinationCallerID:balloonBundleID:urlPreview:
    replyToText:replyToSender:isReaction:reactionType:isReactionAdd:reactedToGUID:poll:isRead:
    dateRead:)
  let date = Date(timeIntervalSince1970: 100)
  let message = grouped(
    1, 2, "sender", "body", date, false, "iMessage", nil, 0, "guid",
    Message.RoutingMetadata(
      replyToGUID: "parent", threadOriginatorGUID: "thread",
      threadOriginatorPart: "part", destinationCallerID: "dest",
      replyToText: "quoted", replyToSender: "other"),
    "balloon", nil, Message.ReactionMetadata(), nil, true, date)
  let flatMessage = flat(
    1, 2, "sender", "body", date, false, "iMessage", nil, 0, "guid", "parent", "thread",
    "part", "dest", "balloon", nil, "quoted", "other", false, nil, nil, nil, nil, true, date)
  #expect(message == flatMessage)
  #expect(message.replyToGUID == "parent")
  #expect(message.editedAt == nil)
  #expect(message.unsentAt == nil)
  #expect(message.mutationEvent == nil)
}

@Test
func historyDoesNotRestoreStaleTextWhenEditedBodyIsEmptyOrMalformed() throws {
  let store = try mutationFixture()
  try store.withConnection { db in
    try db.run(
      "UPDATE message SET attributedBody = ?, date_edited = 2000000000 WHERE ROWID = 1",
      Blob(bytes: Array(archivedAttributedBody(""))))
    try db.run(
      "UPDATE message SET attributedBody = ?, date_edited = 2000000000 WHERE ROWID = 2",
      Blob(bytes: [0, 1, 2]))
    try db.run("UPDATE message SET attributedBody = ? WHERE ROWID = 3", Blob(bytes: [0, 1, 2]))
  }
  let edited = try store.messages(chatID: 1, limit: 10)
  #expect(edited.count == 2)
  #expect(edited.allSatisfy { $0.text.isEmpty && $0.editedAt != nil && $0.unsentAt == nil })
  #expect(try store.messages(chatID: 2, limit: 10).first?.text == "original")
}

private func summaryInfo(parts: Int, retracted: [Int]) throws -> Blob {
  let originalParts = Dictionary(
    uniqueKeysWithValues: (0..<parts).map { ("\($0)", ["lo": $0, "le": 1]) })
  let data = try PropertyListSerialization.data(
    fromPropertyList: ["otr": originalParts, "rp": retracted], format: .binary, options: 0)
  return Blob(bytes: Array(data))
}

@Test
func unsendRecordedOnlyAsRetractedPartsIsUnsent() throws {
  let store = try mutationFixture()
  try store.withConnection { db in
    try db.run(
      """
      UPDATE message SET text = NULL, date_edited = 2000000000, message_summary_info = ?
      WHERE ROWID = 1
      """, try summaryInfo(parts: 1, retracted: [0]))
    try db.run(
      "UPDATE message SET date_edited = 2000000000, message_summary_info = ? WHERE ROWID = 2",
      try summaryInfo(parts: 2, retracted: [1]))
  }
  let messages = try store.messages(chatID: 1, limit: 10)
  let unsent = try #require(messages.first { $0.rowID == 1 })
  #expect(unsent.text.isEmpty)
  #expect(unsent.unsentAt == Date(timeIntervalSince1970: MessageStore.appleEpochOffset + 2))
  let partial = try #require(messages.first { $0.rowID == 2 })
  #expect(partial.text == "original")
  #expect(partial.editedAt != nil)
  #expect(partial.unsentAt == nil)

  let stamps = try store.mutationStamps(chatID: 1)
  #expect(stamps[1]?.event(since: nil) == .unsent)
  #expect(stamps[1]?.event(since: MessageMutationStamp(edited: 1, retracted: 0)) == .unsent)
  #expect(stamps[2]?.event(since: nil) == .edited)
  #expect(try store.mutationMessage(rowID: 1, chatID: 1)?.1 == stamps[1])
}

@Test
func unsendNeedsEveryOriginalPartRetracted() throws {
  func retracted(_ summaryInfo: Data, dateEdited: Int64 = 2, dateRetracted: Int64 = 0) -> Int64 {
    MessageMutationStamp(
      dateEdited: dateEdited, dateRetracted: dateRetracted, summaryInfo: summaryInfo
    ).retracted
  }
  func plist(_ info: [String: Any]) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
  }
  let part: [String: Any] = ["lo": 0, "le": 1]
  #expect(retracted(try plist(["otr": ["0": part], "rp": [0]])) == 2)
  #expect(retracted(try plist(["otr": ["0": part], "rp": [0]]), dateEdited: 0) == 0)
  #expect(retracted(try plist(["otr": ["0": part, "1": part], "rp": [1]])) == 0)
  #expect(retracted(try plist(["otr": ["0": part], "ep": [0]])) == 0)
  #expect(retracted(try plist(["rp": [0]])) == 0)
  #expect(retracted(try plist(["otr": [String: Any](), "rp": [0]])) == 0)
  #expect(retracted(try plist(["otr": ["0": part], "rp": "0"])) == 0)
  #expect(retracted(try plist(["otr": ["0": part], "rp": [Int]()])) == 0)
  #expect(retracted(try plist(["otr": ["0": part, "x": part], "rp": [0]])) == 0)
  #expect(retracted(try plist(["otr": [part], "rp": [0]])) == 0)
  #expect(retracted(Data([0, 1, 2])) == 0)
  #expect(retracted(Data()) == 0)
  #expect(retracted(Data(), dateRetracted: 3) == 3)
}

@Test(.timeLimit(.minutes(1)))
func watcherReportsAnEditThenAnUnsendRecordedOnlyAsRetractedParts() async throws {
  let store = try mutationFixture()
  try store.withConnection { db in
    try db.run(
      """
      UPDATE message SET text = NULL, date_edited = 9000000000, message_summary_info = ?
      WHERE ROWID = 2
      """, try summaryInfo(parts: 1, retracted: [0]))
  }
  let polls = WatcherPollController()
  defer { polls.releaseAll() }
  let baseline = polls.pauseNextPoll()
  let stream = MessageWatcher(store: store, didPoll: polls.didPoll).stream(
    chatID: 1, configuration: .init(debounceInterval: 0, fallbackPollInterval: 0.01))
  await polls.waitUntilPaused(baseline)
  let collector = Task { () throws -> [Message] in
    var result: [Message] = []
    for try await message in stream {
      result.append(message)
      if result.count == 3 { break }
    }
    return result
  }
  defer { collector.cancel() }
  try store.withConnection { db in
    try db.run("UPDATE message SET text = 'edited', date_edited = 2000000000 WHERE ROWID = 1")
  }
  polls.release(baseline)
  await polls.waitForPoll(baseline + 1)
  try store.withConnection { db in
    try db.run(
      """
      UPDATE message SET text = NULL, date_edited = 3000000000, message_summary_info = ?
      WHERE ROWID = 1
      """, try summaryInfo(parts: 1, retracted: [0]))
  }
  await polls.waitForPoll(baseline + 4)
  try store.withConnection { db in
    try db.run(
      """
      INSERT INTO message(ROWID, handle_id, text, guid, date, is_from_me, service)
      VALUES (4, 1, 'next', 'message-4', 4000000000, 0, 'iMessage')
      """)
    try db.run("INSERT INTO chat_message_join VALUES (1, 4)")
  }
  let result = try await collector.value
  #expect(result.map(\.rowID) == [1, 1, 4])
  #expect(result.map(\.mutationEvent) == [.edited, .unsent, nil])
  #expect(result[0].text == "edited")
  #expect(result[1].text.isEmpty)
  #expect(result[1].unsentAt == Date(timeIntervalSince1970: MessageStore.appleEpochOffset + 3))
}

private func insertMessage(_ rowID: Int, dateEdited: Int64 = 0, into store: MessageStore) throws {
  try store.withConnection { db in
    try db.run(
      """
      INSERT INTO message(ROWID, handle_id, text, guid, date, is_from_me, service, date_edited)
      VALUES (?, 1, 'new', ?, 4000000000, 0, 'iMessage', ?)
      """, rowID, "message-\(rowID)", dateEdited)
    try db.run("INSERT INTO chat_message_join VALUES (1, ?)", rowID)
  }
}

private func collectMessages(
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

@Test(.timeLimit(.minutes(1)))
func newMessageArrivesBeforeOlderHistoryIsCheckedForEdits() async throws {
  let store = try mutationFixture()
  try store.withConnection { db in
    try db.run("UPDATE message SET date_edited = 9000000000 WHERE ROWID = 1")
  }
  let polls = WatcherPollController()
  defer { polls.releaseAll() }
  let stream = MessageWatcher(store: store, mutationWindowSize: 1, didPoll: polls.didPoll).stream(
    chatID: 1, configuration: .init(debounceInterval: 0, fallbackPollInterval: 0.01))
  let collector = collectMessages(stream, through: 5)
  defer { collector.cancel() }
  await polls.waitForPoll(8)
  let paused = polls.pauseNextPoll()
  await polls.waitUntilPaused(paused)
  try store.withConnection { db in
    try db.run("UPDATE message SET date_edited = 2000000000 WHERE ROWID = 2")
  }
  try insertMessage(4, into: store)
  polls.release(paused)
  await polls.waitForPoll(paused + 8)
  try insertMessage(5, into: store)

  let result = try await collector.value
  #expect(result.map(\.rowID) == [4, 2, 5])
  #expect(result.map(\.mutationEvent) == [nil, .edited, nil])
}

@Test(.timeLimit(.minutes(1)))
func editMadeWhileOlderHistoryIsFirstReadIsReported() async throws {
  let store = try mutationFixture()
  try store.withConnection { db in
    try db.run("UPDATE message SET date_edited = 9000000000 WHERE ROWID = 1")
  }
  let polls = WatcherPollController()
  defer { polls.releaseAll() }
  let baseline = polls.pauseNextPoll()
  let stream = MessageWatcher(store: store, mutationWindowSize: 1, didPoll: polls.didPoll).stream(
    chatID: 1, configuration: .init(debounceInterval: 0, fallbackPollInterval: 0.01))
  let collector = collectMessages(stream, through: 4)
  defer { collector.cancel() }
  await polls.waitUntilPaused(baseline)
  let now = Int64((Date().timeIntervalSince1970 - MessageStore.appleEpochOffset) * 1_000_000_000)
  try store.withConnection { db in
    try db.run("UPDATE message SET date_edited = ? WHERE ROWID = 2", now + 1_000_000_000)
  }
  polls.release(baseline)
  await polls.waitForPoll(baseline + 8)
  try insertMessage(4, into: store)

  let result = try await collector.value
  #expect(result.map(\.rowID) == [2, 4])
  #expect(result.map(\.mutationEvent) == [.edited, nil])
}

@Test(.timeLimit(.minutes(1)))
func editedArrivalsBeyondTheNewestWindowAreNotReplayed() async throws {
  let store = try mutationFixture()
  let polls = WatcherPollController()
  defer { polls.releaseAll() }
  let stream = MessageWatcher(store: store, mutationWindowSize: 1, didPoll: polls.didPoll).stream(
    chatID: 1, configuration: .init(debounceInterval: 0, fallbackPollInterval: 0.01))
  let collector = collectMessages(stream, through: 7)
  defer { collector.cancel() }
  await polls.waitForPoll(8)
  let paused = polls.pauseNextPoll()
  await polls.waitUntilPaused(paused)
  for rowID in 4...6 { try insertMessage(rowID, dateEdited: 5_000_000_000, into: store) }
  polls.release(paused)
  await polls.waitForPoll(paused + 12)
  try insertMessage(7, into: store)

  let result = try await collector.value
  #expect(result.map(\.rowID) == [4, 5, 6, 7])
  #expect(result.allSatisfy { $0.mutationEvent == nil })
}

@Test
func mutationWindowsCoverEveryRowOnceAcrossGaps() throws {
  let store = try mutationFixture()
  try store.withConnection { db in
    try db.run("UPDATE message SET ROWID = 90000 WHERE ROWID = 3")
    try db.run("UPDATE message SET date_edited = 2000000000")
  }
  let newest = try store.newestMutationWindow(chatID: nil, rowLimit: 1)
  #expect(newest.stamps.keys.sorted() == [90000])
  var older = Int64.min...(try #require(newest.olderRowsEnd))
  var windows: [[Int64]] = []
  while windows.count < 2 {
    let window = try store.oldestMutationWindow(chatID: nil, in: older, rowLimit: 1)
    windows.append(window.stamps.keys.sorted())
    if window.rowIDs.upperBound == older.upperBound { break }
    older = (window.rowIDs.upperBound + 1)...older.upperBound
  }
  #expect(windows == [[1], [2]])
}
