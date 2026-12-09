import Commander
import Foundation
import SQLite
import Testing

@testable import IMsgCore
@testable import IMsgRPC
@testable import imsg

@Test(.timeLimit(.minutes(1)))
func editHistoryIsOptInOrderedAndSuppressesWithdrawnParts() async throws {
  let path = try editHistoryFixture()
  defer { try? FileManager.default.removeItem(atPath: path) }
  let store = try MessageStore(path: path)
  let message = try #require(store.messages(chatID: 1, limit: 1).first)
  let defaultPayload = try buildMessagePayload(
    store: store, message: message, includeAttachments: false, includeReactions: false)
  #expect(defaultPayload["edit_history"] == nil)
  #expect(defaultPayload["unsent_parts"] == nil)

  let values = ParsedValues(
    positional: [], options: ["db": [path], "chatID": ["1"]],
    flags: ["jsonOutput", "noContacts", "editHistory"])
  let (json, _) = try await StdoutCapture.capture {
    try await HistoryCommand.run(values: values, runtime: RuntimeOptions(parsedValues: values))
  }
  try expectEditHistory(commandTestJSONObject(from: json))
  let output = TestRPCOutput()
  let server = RPCServer(store: store, verbose: false, output: output)
  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":1,"method":"messages.history","params":{"chat_id":1,"include_edit_history":true}}"#
  )
  let result = try #require(output.responses.first?["result"] as? [String: Any])
  let messages = try #require(result["messages"] as? [[String: Any]])
  try expectEditHistory(#require(messages.first))

  let (watched, _) = try await StdoutCapture.capture {
    try await WatchCommand.run(
      values: values, runtime: RuntimeOptions(parsedValues: values),
      storeFactory: { _ in store }, contactResolverFactory: { NoOpContactResolver() },
      streamProvider: { _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(message)
          continuation.finish()
        }
      })
  }
  try expectEditHistory(commandTestJSONObject(from: watched))

  let watchOutput = TestRPCOutput()
  let watchServer = RPCServer(
    store: store, verbose: false, output: watchOutput,
    watchStreamProvider: { _, _, _, _, _ in
      AsyncThrowingStream { continuation in
        continuation.yield(message)
        continuation.finish()
      }
    })
  await watchServer.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":2,"method":"watch.subscribe","params":{"include_edit_history":true}}"#)
  await watchServer.subscriptions.waitUntilEmpty()
  let notification = try #require(watchOutput.notifications.first?["params"] as? [String: Any])
  try expectEditHistory(#require(notification["message"] as? [String: Any]))
}

@Test
func editHistoryIsAbsentOnOlderSchemasAndFullUnsendHidesVersions() throws {
  let legacy = try CommandTestDatabase.makeStoreForRPC()
  #expect(try legacy.editHistory(for: 5) == nil)
  let path = try editHistoryFixture()
  defer { try? FileManager.default.removeItem(atPath: path) }
  let db = try Connection(path)
  try db.run("UPDATE message SET date_retracted = 2000000000")
  let store = try MessageStore(path: path)
  let message = try #require(store.messages(chatID: 1, limit: 1).first)
  let payload = try buildMessagePayload(
    store: store, message: message, includeAttachments: false, includeReactions: false,
    includeEditHistory: true)
  #expect((payload["edit_history"] as? [String: [String]])?.isEmpty == true)
  #expect(payload["text"] as? String == "")
  #expect(payload["unsent_parts"] as? [Int] == [1, 3])
}

private func expectEditHistory(_ payload: [String: Any]) throws {
  let history = try #require(payload["edit_history"] as? [String: [String]])
  #expect(history["0"] == ["first", "second"])
  #expect(history["2"] == ["zero first", "zero second"])
  #expect(history["1"] == nil)
  #expect(history.count == 2)
  #expect(payload["unsent_parts"] as? [Int] == [1, 3])
}

private func editHistoryFixture() throws -> String {
  let path = try CommandTestDatabase.makePath()
  let db = try Connection(path)
  try db.execute("ALTER TABLE message ADD COLUMN message_summary_info BLOB")
  try db.execute("ALTER TABLE message ADD COLUMN date_edited INTEGER DEFAULT 0")
  try db.execute("ALTER TABLE message ADD COLUMN date_retracted INTEGER DEFAULT 0")
  func version(_ text: String, _ date: Int) -> [String: Any] {
    ["d": date, "t": NSArchiver.archivedData(withRootObject: NSAttributedString(string: text))]
  }
  let info: [String: Any] = [
    "ec": [
      "0": [version("second", 200), version("first", 100)],
      "1": [version("withdrawn secret", 100)],
      "2": [version("zero first", 0), version("zero second", 0)],
      "invalid": [version("ignored", 0)],
      "-1": [version("ignored", 0)],
    ],
    "rp": [3, 1, 1],
  ]
  let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
  try db.run("UPDATE message SET message_summary_info = ?", Blob(bytes: Array(data)))
  return path
}
