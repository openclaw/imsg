import Foundation
import SQLite
import Testing

@testable import IMsgCore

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
  let collector = collectMutationMessages(stream, through: 5)
  defer { collector.cancel() }
  await polls.waitForPoll(8)
  let paused = polls.pauseNextPoll()
  await polls.waitUntilPaused(paused)
  try store.withConnection { db in
    try db.run("UPDATE message SET date_edited = 2000000000 WHERE ROWID = 2")
  }
  try insertMutationMessage(4, into: store)
  polls.release(paused)
  await polls.waitForPoll(paused + 8)
  try insertMutationMessage(5, into: store)

  let result = try await collector.value
  #expect(result.map(\.rowID) == [4, 2, 5])
  #expect(result.map(\.mutationEvent) == [nil, .edited, nil])
}

@Test(.timeLimit(.minutes(1)))
func changesMadeWhileOlderHistoryIsFirstReadAreReportedWhateverTheirDates() async throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let store = try mutationFixture(path: folder.appendingPathComponent("chat.db").path)
  for rowID in 4...7 { try insertMutationMessage(rowID, into: store) }
  try store.withConnection { db in
    try db.run("UPDATE message SET date_edited = 9000000000 WHERE ROWID = 1")
  }
  let polls = WatcherPollController()
  defer { polls.releaseAll() }
  let baseline = polls.pauseNextPoll()
  let stream = MessageWatcher(store: store, mutationWindowSize: 1, didPoll: polls.didPoll).stream(
    chatID: 1, configuration: .init(debounceInterval: 0, fallbackPollInterval: 0.01))
  let collector = collectMutationMessages(stream, through: 9)
  defer { collector.cancel() }
  await polls.waitUntilPaused(baseline)
  try store.withConnection { db in
    try db.run("UPDATE message SET date_edited = 2000000000 WHERE ROWID = 2")
    try db.run("UPDATE message SET date_retracted = 2000000000 WHERE ROWID = 4")
  }
  try insertMutationMessage(8, into: store)
  polls.release(baseline)
  await polls.waitForPoll(baseline + 40)
  try insertMutationMessage(9, into: store)

  let result = try await collector.value
  #expect(result.map(\.rowID) == [8, 2, 4, 9])
  #expect(result.map(\.mutationEvent) == [nil, .edited, .unsent, nil])
}

@Test
func editsWaitingForAChatUseTheBudgetWithoutHidingLaterEdits() throws {
  let store = try mutationFixture()
  var tracker = MessageMutationTracker(store: store, chatID: nil, windowSize: 10, batchLimit: 1)
  try tracker.recordBaseline()
  try store.withConnection { db in
    try db.run("DELETE FROM chat_message_join WHERE message_id IN (1, 2)")
    try db.run("UPDATE message SET date_edited = 2000000000")
  }
  var reported: [Int64] = []
  let report: (Message) -> Bool = {
    reported.append($0.rowID)
    return true
  }
  #expect(try !tracker.checkNewestRows(through: 3, report: report))
  #expect(try !tracker.checkNewestRows(through: 3, report: report))
  #expect(reported.isEmpty)
  #expect(try tracker.checkNewestRows(through: 3, report: report))
  #expect(reported == [3])

  try store.withConnection { db in
    try db.run("INSERT INTO chat_message_join VALUES (1, 1), (1, 2)")
  }
  #expect(try !tracker.checkNewestRows(through: 3, report: report))
  #expect(try tracker.checkNewestRows(through: 3, report: report))
  #expect(reported == [3, 1, 2])
}

@Test
func removingStampsKeepsRowsOutsideTheWindow() {
  let stamp = MessageMutationStamp(edited: 1, retracted: 0)
  var stamps = MessageMutationStamps()
  stamps.recordMissing([5: stamp, 1: stamp, 9: stamp, 3: stamp])
  stamps.removeRows(in: 2...6, notIn: [5: stamp])
  #expect([1, 3, 5, 9].map { stamps[$0] != nil } == [true, false, true, true])
  stamps.removeRows(in: .min ... .max, notIn: [:])
  #expect([1, 5, 9].allSatisfy { stamps[$0] == nil })
}

@Test(.timeLimit(.minutes(1)))
func editedArrivalsBeyondTheNewestWindowAreNotReplayed() async throws {
  let store = try mutationFixture()
  let polls = WatcherPollController()
  defer { polls.releaseAll() }
  let stream = MessageWatcher(store: store, mutationWindowSize: 1, didPoll: polls.didPoll).stream(
    chatID: 1, configuration: .init(debounceInterval: 0, fallbackPollInterval: 0.01))
  let collector = collectMutationMessages(stream, through: 7)
  defer { collector.cancel() }
  await polls.waitForPoll(8)
  let paused = polls.pauseNextPoll()
  await polls.waitUntilPaused(paused)
  for rowID in 4...6 { try insertMutationMessage(rowID, dateEdited: 5_000_000_000, into: store) }
  polls.release(paused)
  await polls.waitForPoll(paused + 12)
  try insertMutationMessage(7, into: store)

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

@Test
func editIsNotMissedWhenTheBaselineEndsPartWayThroughACheck() throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let store = try mutationFixture(path: folder.appendingPathComponent("chat.db").path)
  for rowID in 4...6 { try insertMutationMessage(rowID, into: store) }
  var tracker = MessageMutationTracker(store: store, chatID: nil, windowSize: 3, batchLimit: 1)
  try tracker.recordBaseline()
  // Deleting the newest row moves row 3 into the newest window before its baseline is read.
  try store.withConnection { db in
    try db.run("DELETE FROM message WHERE ROWID = 6")
    try db.run("UPDATE message SET date_edited = 2000000000 WHERE ROWID IN (3, 4, 5)")
  }
  var reported: [Int64] = []
  let report: (Message) -> Bool = {
    reported.append($0.rowID)
    return true
  }
  #expect(try !tracker.checkNewestRows(through: 6, report: report))
  #expect(reported == [4])
  for _ in 1...6 {
    try tracker.checkOlderRows(through: 6, report: report)
    _ = try tracker.checkNewestRows(through: 6, report: report)
  }
  #expect(reported == [4, 3, 5])
}

@Test(.timeLimit(.minutes(1)))
func watchThatChecksNoEditsLetsMessagesEmptyItsWriteAheadLog() async throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let store = try mutationFixture(path: folder.appendingPathComponent("chat.db").path)
  let polls = WatcherPollController()
  defer { polls.releaseAll() }
  let stream = MessageWatcher(store: store, mutationWindowSize: 1, didPoll: polls.didPoll).stream(
    configuration: .init(debounceInterval: 0, fallbackPollInterval: 0.01, batchLimit: 0))
  let collector = collectMutationMessages(stream, through: 9)
  defer { collector.cancel() }
  await polls.waitForPoll(2)
  try insertMutationMessage(4, into: store)
  let blocked = try store.withConnection { db in
    try db.scalar("PRAGMA wal_checkpoint(TRUNCATE)") as? Int64
  }
  #expect(blocked == 0)
}
