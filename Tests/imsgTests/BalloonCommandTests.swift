import Commander
import Foundation
import Testing

@testable import IMsgCore
@testable import IMsgRPC
@testable import imsg

private let prefix = ExtensionBalloonRequest.balloonIDPrefix
private let balloonID = prefix + "ABCDE12345:com.example.app.messages"
private let payloadURL = "data:;base64,eyJ2IjoxfQ=="

private func baseOptions(_ extra: [String: [String]?] = [:]) -> [String: [String]] {
  var options: [String: [String]] = [
    "chat": ["iMessage;-;+15551234567"],
    "balloonId": [balloonID],
    "url": [payloadURL],
    "appName": ["Example"],
    "summary": ["Approve the import?"],
  ]
  for (key, value) in extra { options[key] = value }
  return options
}

private func runBalloon(
  _ options: [String: [String]],
  bridge: @escaping (BridgeAction, [String: Any]) async throws -> [String: Any] = { _, _ in
    Issue.record("bridge must not be called")
    return [:]
  }
) async throws -> String {
  let parsed = ParsedValues(positional: [], options: options, flags: [])
  let store = try CommandTestDatabase.makeStoreForRPC()
  let (output, _) = try await StdoutCapture.capture {
    try await BalloonCommand.run(
      values: parsed, runtime: RuntimeOptions(parsedValues: parsed),
      storeFactory: { _ in store }, invokeBridge: bridge)
  }
  return output
}

private func expectFailure(_ options: [String: [String]], message: String) async {
  let error = await #expect(throws: (any Error).self) { _ = try await runBalloon(options) }
  #expect(error.map { String(describing: $0) } == message)
}

private func temporaryDirectory() throws -> URL {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  return directory
}

private let refusedIDs: [String] = [
  prefix + "0000000000:com.apple.messages.Polls",
  prefix + "ABCDE12345:com.apple.Passbook.ext",
  prefix + "ABCDE12345:Com.Apple.x",
  prefix + "ABCDE12345",
  prefix + "ABCDE12345:",
  prefix + ":com.example.app",
  prefix + "ABCDE12345:com.example:app",
  "com.apple.messages.URLBalloonProvider",
]

@Test(arguments: refusedIDs)
func balloonIDRefusesNonThirdPartyIDs(id: String) {
  #expect(!ExtensionBalloonRequest.isThirdPartyBalloonID(id))
}

@Test
func balloonIDAcceptsThirdPartyExtension() {
  #expect(ExtensionBalloonRequest.isThirdPartyBalloonID(balloonID))
}

private let refusals: [([String: [String]], ExtensionBalloonRequest.ValidationError)] = [
  (["url": ["http://example.com"]], .url),
  (["url": [#"data:,{"v": 1}"#]], .url),
  (["session": ["not-a-uuid"]], .sessionID),
  (["replace": ["orig-guid"]], .replaceNeedsSession),
  (["session": [UUID().uuidString], "replace": ["  "]], .blank("--replace")),
  (["session": [""]], .blank("--session")),
  (["appIcon": [" "]], .blank("--app-icon")),
  (["appIcon": ["/nonexistent/icon.jpg"]], .appIconFile),
  (["appIcon": ["/"]], .appIconFile),
  (["balloonId": [prefix + "0000000000:com.apple.messages.Polls"]], .balloonID),
  (["urlFile": ["/tmp/payload.url"]], .urlAndURLFile),
]

@Test(arguments: refusals)
func balloonCommandRefusesBeforeBridge(
  extra: [String: [String]], error: ExtensionBalloonRequest.ValidationError
) async {
  await #expect(throws: error) { _ = try await runBalloon(baseOptions(extra)) }
}

@Test(arguments: [
  ("chat", "chat"), ("balloonId", "balloon-id"), ("url", "url"), ("appName", "app-name"),
  ("summary", "summary"),
])
func balloonCommandRequiresOption(label: String, flag: String) async {
  await expectFailure(
    baseOptions([label: ["  "]]), message: "Missing required option: --\(flag)")
}

@Test
func balloonCommandSendInvokesBalloonBridge() async throws {
  let session = UUID().uuidString
  var captured: (action: BridgeAction, params: [String: Any])?
  let output = try await runBalloon(
    baseOptions([
      "caption": ["Approve?"], "subcaption": ["2 items"],
      "session": [" \(session) "], "replace": ["orig-guid"],
    ]),
    bridge: { action, params in
      captured = (action, params)
      return ["messageGuid": "balloon-guid", "sessionIdentifier": session]
    })
  #expect(captured?.action == .sendBalloon)
  let params = try #require(captured?.params)
  #expect(params["chatGuid"] as? String == "iMessage;-;+15551234567")
  #expect(params["balloonBundleID"] as? String == balloonID)
  #expect(params["url"] as? String == payloadURL)
  #expect(params["appName"] as? String == "Example")
  #expect(params["summary"] as? String == "Approve the import?")
  #expect(params["caption"] as? String == "Approve?")
  #expect(params["subcaption"] as? String == "2 items")
  #expect(params["sessionIdentifier"] as? String == session)
  #expect(params["replaceMessageGuid"] as? String == "orig-guid")
  #expect(output.contains("balloon: sent (guid=balloon-guid) session=\(session)"))
}

@Test
func balloonCommandReportsQueuedWithSession() async throws {
  let output = try await runBalloon(baseOptions()) { _, _ in
    ["messageGuid": "", "sessionIdentifier": "SESSION"]
  }
  #expect(output.contains("balloon: queued session=SESSION"))
}

@Test
func balloonCommandPassesNumericChatThrough() async throws {
  var params: [String: Any] = [:]
  _ = try await runBalloon(baseOptions(["chat": ["1"]])) { _, sent in
    params = sent
    return [:]
  }
  #expect(params["chatGuid"] as? String == "1")
}

@Test
func balloonCommandReadsURLFileAndChatID() async throws {
  let directory = try temporaryDirectory()
  defer { try? FileManager.default.removeItem(at: directory) }
  let urlFile = directory.appendingPathComponent("payload.url")
  try "\(payloadURL)\n".write(to: urlFile, atomically: true, encoding: .utf8)

  var params: [String: Any] = [:]
  _ = try await runBalloon(
    baseOptions(["url": nil, "chat": nil, "urlFile": [urlFile.path], "chatID": ["1"]])
  ) { _, sent in
    params = sent
    return [:]
  }
  #expect(params["url"] as? String == payloadURL)
  #expect(params["chatGuid"] as? String == "iMessage;+;chat123")
}

@Test
func balloonCommandOmitsAppIconByDefault() async throws {
  var params: [String: Any] = [:]
  _ = try await runBalloon(baseOptions()) { _, sent in
    params = sent
    return [:]
  }
  #expect(
    Set(params.keys) == ["chatGuid", "balloonBundleID", "url", "appName", "summary"])
}

@Test(arguments: ["public.jpeg", "public.png"])
func balloonCommandSendsAppIconBytes(type: String) async throws {
  let icon = try BalloonIconFixture.image(type: type)
  var params: [String: Any] = [:]
  try await BalloonIconFixture.withFile(icon) { file in
    _ = try await runBalloon(baseOptions(["appIcon": [file.path]])) { _, sent in
      params = sent
      return [:]
    }
  }
  #expect(params["appIcon"] as? String == icon.base64EncodedString())
}

@Test
func balloonAppIconAcceptsLimits() async throws {
  let largest = BalloonIconFixture.padded(try BalloonIconFixture.image(), to: 16 * 1024)
  let widest = try BalloonIconFixture.image(width: 1024, height: 1, type: "public.png")
  for icon in [largest, widest] {
    let loaded = try await BalloonIconFixture.withFile(icon) {
      try ExtensionBalloonRequest.loadAppIcon(path: $0.path)
    }
    #expect(loaded == icon)
  }
}

@Test
func balloonAppIconRefusesUnsupportedFiles() async throws {
  let jpeg = try BalloonIconFixture.image()
  let refused: [(Data, ExtensionBalloonRequest.ValidationError)] = [
    (Data(), .appIconSize),
    (BalloonIconFixture.padded(jpeg, to: 16 * 1024 + 1), .appIconSize),
    (Data("not an image".utf8), .appIconImage),
    (Data(jpeg.prefix(4)), .appIconImage),
    (try BalloonIconFixture.image(width: 8, height: 8, type: "public.tiff"), .appIconImage),
    (try BalloonIconFixture.image(width: 1025, height: 1, type: "public.png"), .appIconImage),
    (try BalloonIconFixture.image(width: 1, height: 1025, type: "public.png"), .appIconImage),
  ]
  for (data, error) in refused {
    _ = try await BalloonIconFixture.withFile(data) { file in
      await #expect(throws: error) {
        _ = try await runBalloon(baseOptions(["appIcon": [file.path]]))
      }
    }
  }
}

@Test
func balloonAppIconFollowsSymlinksAndRefusesFIFO() async throws {
  let directory = try temporaryDirectory()
  defer { try? FileManager.default.removeItem(at: directory) }
  let icon = try BalloonIconFixture.image()
  let file = directory.appendingPathComponent("icon.jpg")
  let link = directory.appendingPathComponent("link.jpg")
  let fifo = directory.appendingPathComponent("fifo.jpg")
  try icon.write(to: file)
  try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
  #expect(mkfifo(fifo.path, 0o600) == 0)

  #expect(try ExtensionBalloonRequest.loadAppIcon(path: link.path) == icon)
  #expect(throws: ExtensionBalloonRequest.ValidationError.appIconFile) {
    try ExtensionBalloonRequest.loadAppIcon(path: fifo.path)
  }
}
