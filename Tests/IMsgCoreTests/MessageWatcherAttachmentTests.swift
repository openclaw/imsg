import Foundation
import Testing

@testable import IMsgCore

@Test(.timeLimit(.minutes(1)))
func messageWatcherWaitsForDownloadingAttachment() async throws {
  let fixture = try WatcherTestDatabase.makeMutableStore()
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let file = root.appendingPathComponent("photo.jpg")
  try fixture.insertMessage(1, "photo")
  try fixture.store.withConnection { db in
    try db.execute(
      """
      CREATE TABLE attachment (
        ROWID INTEGER PRIMARY KEY, filename TEXT, transfer_name TEXT, uti TEXT,
        mime_type TEXT, total_bytes INTEGER, is_sticker INTEGER
      );
      """)
    try db.run(
      "INSERT INTO attachment VALUES (1, ?, 'photo.jpg', 'public.jpeg', 'image/jpeg', 5, 0)",
      file.path)
    try db.run("INSERT INTO message_attachment_join VALUES (1, 1)")
  }
  #expect(try fixture.store.attachments(for: 1).first?.missing == true)
  let polls = WatcherPollController()
  defer { polls.releaseAll() }
  let firstPoll = polls.pauseNextPoll()
  let watcher = MessageWatcher(
    store: fixture.store,
    didPoll: polls.didPoll,
    willYield: { _ in
      #expect(FileManager.default.fileExists(atPath: file.path))
    }
  )
  let stream = watcher.stream(
    sinceRowID: -1,
    configuration: MessageWatcherConfiguration(
      debounceInterval: 0.02, fallbackPollInterval: nil, attachmentWaitTimeout: 1
    )
  )
  // Finish the download after the first poll has observed the missing file.
  await polls.waitUntilPaused(firstPoll)
  try Data("photo".utf8).write(to: file)
  polls.release(firstPoll)
  var iterator = stream.makeAsyncIterator()
  let message = try #require(try await iterator.next())
  let attachments = try fixture.store.attachments(for: message.rowID)
  #expect(attachments.count == 1)
  #expect(attachments.first?.missing == false)
}

@Test(.timeLimit(.minutes(1)), arguments: [0.0, 0.05])
func messageWatcherBoundsMissingAttachmentWait(timeout: TimeInterval) async throws {
  let fixture = try WatcherTestDatabase.makeMutableStore()
  try fixture.insertMessage(1, "missing photo")
  try fixture.insertMessage(2, "later text")
  try fixture.store.withConnection { db in
    try db.execute(
      """
      CREATE TABLE attachment (
        ROWID INTEGER PRIMARY KEY, filename TEXT, transfer_name TEXT, uti TEXT,
        mime_type TEXT, total_bytes INTEGER, is_sticker INTEGER
      );
      INSERT INTO attachment VALUES (1, '', 'missing.jpg', 'public.jpeg', 'image/jpeg', 5, 0);
      INSERT INTO message_attachment_join VALUES (1, 1);
      """)
  }
  let clock = ContinuousClock()
  let start = clock.now
  let stream = MessageWatcher(store: fixture.store).stream(
    sinceRowID: -1,
    configuration: MessageWatcherConfiguration(
      debounceInterval: 0, fallbackPollInterval: nil, attachmentWaitTimeout: timeout
    )
  )
  var received: [Int64] = []
  for try await message in stream {
    received.append(message.rowID)
    if received.count == 2 { break }
  }
  #expect(received == [1, 2])
  #expect(clock.now - start >= .seconds(timeout))
  #expect(try fixture.store.attachments(for: 1).first?.missing == true)
}
