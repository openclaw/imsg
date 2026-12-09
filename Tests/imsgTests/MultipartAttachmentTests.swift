import Commander
import Foundation
import Testing

@testable import IMsgCore
@testable import IMsgRPC
@testable import imsg

@Test
func rpcMultipartFilesPrepareBeforeSingleDispatch() async throws {
  let store = try CommandTestDatabase.makeStoreForRPC()
  _ = try store.withConnection { try $0.run("ALTER TABLE message ADD COLUMN guid TEXT") }
  let output = TestRPCOutput()
  var actions: [BridgeAction] = []
  var staged: [String] = []
  var captured: [[String: Any]] = []
  let server = RPCServer(
    store: store, verbose: false, output: output,
    invokeBridge: { action, params in
      actions.append(action)
      if action == .status { return ["multipart_attachments": true] }
      #expect(staged == ["/fixture/one.png", "/fixture/two.jpg"])
      captured = params["parts"] as? [[String: Any]] ?? []
      _ = try store.withConnection { db in
        try db.run(
          "INSERT INTO message(ROWID, handle_id, text, date, is_from_me, service, guid) "
            + "VALUES (6, 1, 'caption', ?, 1, 'iMessage', 'grouped-files')",
          CommandTestDatabase.appleEpoch(Date()))
        try db.run("INSERT INTO chat_message_join(chat_id, message_id) VALUES (1, 6)")
      }
      return ["messageGuid": "grouped-files", "chatGuid": "iMessage;+;chat123"]
    },
    stageAttachment: { path in
      staged.append(path)
      return "/staged/" + URL(fileURLWithPath: path).lastPathComponent
    })
  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":1,"method":"send.multipart","params":{"chat_id":1,"parts":["#
      + #"{"file":"/fixture/one.png"},{"text":"caption"},{"file":"/fixture/two.jpg"}]}}"#
  )
  #expect(output.errors.isEmpty)
  #expect(actions == [.status, .sendMultipart])
  #expect(captured.count == 3)
  #expect(captured.first?["filePath"] as? String == "/staged/one.png")
  #expect(captured.dropFirst().first?["text"] as? String == "caption")
  #expect(captured.last?["filePath"] as? String == "/staged/two.jpg")
  let result = output.responses.first?["result"] as? [String: Any]
  #expect(result?["parts_count"] as? Int == 3)
  #expect(result?["guid"] as? String == "grouped-files")
}

@Test
func multipartOldHelperAndPreparationFailureNeverDispatch() async throws {
  for supportsFiles in [false, true] {
    let output = TestRPCOutput()
    var actions: [BridgeAction] = []
    var staged: [String] = []
    let server = RPCServer(
      store: try CommandTestDatabase.makeStoreForRPC(), verbose: false, output: output,
      invokeBridge: { action, _ in
        actions.append(action)
        return ["multipart_attachments": supportsFiles]
      },
      stageAttachment: { path in
        staged.append(path)
        if path.hasSuffix("two.jpg") { throw CocoaError(.fileNoSuchFile) }
        return path
      })
    await server.handleLineForTesting(
      #"{"jsonrpc":"2.0","id":1,"method":"send.multipart","params":{"chat_id":1,"parts":["#
        + #"{"file":"/fixture/one.png"},{"file":"/fixture/two.jpg"}]}}"#
    )
    #expect(actions == [.status])
    #expect(staged.count == (supportsFiles ? 2 : 0))
    #expect(output.responses.isEmpty)
    let error = try #require(output.errors.first?["error"] as? [String: Any])
    let data = try #require(error["data"] as? [String: Any])
    #expect(data["disposition"] as? String == "not_started")
  }
}

@Test
func multipartValidatesEveryPartBeforePreparingAnyFile() async throws {
  let output = TestRPCOutput()
  var calls = 0
  let server = RPCServer(
    store: try CommandTestDatabase.makeStoreForRPC(), verbose: false, output: output,
    invokeBridge: { _, _ in
      calls += 1
      return [:]
    },
    stageAttachment: { path in
      calls += 1
      return path
    })
  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":1,"method":"send.multipart","params":{"chat_id":1,"parts":["#
      + #"{"file":"/fixture/one.png"},{"text":"ambiguous","file":"/fixture/two.jpg"}]}}"#
  )
  #expect(calls == 0)
  #expect(output.errors.count == 1)
}

@Test
func multipartCLIUsesOneGroupedBridgeCall() async throws {
  let values = ParsedValues(
    positional: [],
    options: [
      "chat": ["iMessage;+;synthetic"],
      "parts": [#"[{"text":"caption"},{"file":"/fixture/one.png"},{"file":"/fixture/two.jpg"}]"#],
    ], flags: ["jsonOutput"])
  var actions: [BridgeAction] = []
  var captured: [[String: Any]] = []
  var staged: [String] = []
  _ = try await StdoutCapture.capture {
    try await SendMultipartCommand.run(
      values: values, runtime: RuntimeOptions(parsedValues: values),
      invokeBridge: { action, params in
        actions.append(action)
        if action == .status { return ["multipart_attachments": true] }
        captured = params["parts"] as? [[String: Any]] ?? []
        return ["messageGuid": "synthetic-guid", "parts_count": 3]
      },
      stageAttachment: { path in
        staged.append(path)
        return "/staged" + path
      })
  }
  #expect(actions == [.status, .sendMultipart])
  #expect(staged.count == 2)
  #expect(captured.first?["text"] as? String == "caption")
  #expect(captured.last?["filePath"] as? String == "/staged/fixture/two.jpg")
}
