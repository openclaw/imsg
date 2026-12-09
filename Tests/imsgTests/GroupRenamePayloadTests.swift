import Commander
import Foundation
import SQLite
import Testing

@testable import IMsgCore
@testable import IMsgRPC
@testable import imsg

@Test
func groupRenamesPreserveHistoricalNamesAndExplicitRemoval() async throws {
  let path = try CommandTestDatabase.makePath()
  defer { try? FileManager.default.removeItem(atPath: path) }
  let db = try Connection(path)
  try db.execute("ALTER TABLE message ADD COLUMN item_type INTEGER DEFAULT 0")
  try db.execute("ALTER TABLE message ADD COLUMN group_title TEXT")
  try db.run("UPDATE chat SET display_name = 'Stale name'")
  try db.run("UPDATE message SET item_type = 2, text = NULL, group_title = 'Historical name'")
  let store = try MessageStore(path: path)
  let named = try #require(store.messages(chatID: 1, limit: 1).first)
  let namedPayload = try buildMessagePayload(
    store: store, message: named, includeAttachments: false, includeReactions: false)
  #expect(namedPayload["item_type"] as? Int == 2)
  #expect(namedPayload["group_title"] as? String == "Historical name")
  #expect(namedPayload["chat_name"] as? String == "Stale name")
  #expect(namedPayload["type"] == nil)

  try db.run("UPDATE message SET group_title = NULL")
  let removed = try #require(store.messagesAfter(afterRowID: 0, chatID: 1, limit: 10).first)
  let removedPayload = try buildMessagePayload(
    store: store, message: removed, includeAttachments: false, includeReactions: false)
  #expect(removedPayload["item_type"] as? Int == 2)
  #expect(removedPayload["group_title"] is NSNull)

  let values = ParsedValues(
    positional: [], options: ["db": [path], "chatID": ["1"]], flags: ["jsonOutput", "noContacts"])
  let (json, _) = try await StdoutCapture.capture {
    try await HistoryCommand.run(values: values, runtime: RuntimeOptions(parsedValues: values))
  }
  #expect(try commandTestJSONObject(from: json)["group_title"] is NSNull)
  let output = TestRPCOutput()
  let server = RPCServer(store: store, verbose: false, output: output)
  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":1,"method":"messages.history","params":{"chat_id":1}}"#)
  let result = try #require(output.responses.first?["result"] as? [String: Any])
  let messages = try #require(result["messages"] as? [[String: Any]])
  #expect(messages.first?["group_title"] is NSNull)

  let (watched, _) = try await StdoutCapture.capture {
    try await WatchCommand.run(
      values: values, runtime: RuntimeOptions(parsedValues: values),
      storeFactory: { _ in store }, contactResolverFactory: { NoOpContactResolver() },
      streamProvider: { _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(removed)
          continuation.finish()
        }
      })
  }
  #expect(try commandTestJSONObject(from: watched)["group_title"] is NSNull)

  let watchOutput = TestRPCOutput()
  let watchServer = RPCServer(
    store: store, verbose: false, output: watchOutput,
    watchStreamProvider: { _, _, _, _, _ in
      AsyncThrowingStream {
        $0.yield(removed)
        $0.finish()
      }
    })
  await watchServer.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":2,"method":"watch.subscribe","params":{"chat_id":1}}"#)
  await watchServer.subscriptions.waitUntilEmpty()
  let notification = try #require(watchOutput.notifications.first?["params"] as? [String: Any])
  let event = try #require(notification["message"] as? [String: Any])
  #expect(event["group_title"] is NSNull)
}

@Test
func unavailableGroupColumnsAreOmitted() throws {
  let store = try CommandTestDatabase.makeStoreForRPC()
  let message = try #require(store.messages(chatID: 1, limit: 1).first)
  let payload = try buildMessagePayload(
    store: store, message: message, includeAttachments: false, includeReactions: false)
  #expect(payload["item_type"] == nil)
  #expect(payload["group_title"] == nil)
}

@Test
func missingGroupTitleColumnDoesNotImplyNameRemoval() throws {
  let path = try CommandTestDatabase.makePath()
  defer { try? FileManager.default.removeItem(atPath: path) }
  let db = try Connection(path)
  try db.execute("ALTER TABLE message ADD COLUMN item_type INTEGER DEFAULT 2")
  let store = try MessageStore(path: path)
  let message = try #require(store.messages(chatID: 1, limit: 1).first)
  let payload = try buildMessagePayload(
    store: store, message: message, includeAttachments: false, includeReactions: false)
  #expect(payload["item_type"] as? Int == 2)
  #expect(payload["group_title"] == nil)
}
