import Foundation
import Testing

@testable import IMsgCore
@testable import IMsgRPC
@testable import imsg

private let balloonID =
  ExtensionBalloonRequest.balloonIDPrefix + "ABCDE12345:com.example.app.messages"

private func request(_ params: String) -> String {
  #"{"jsonrpc":"2.0","id":1,"method":"send.balloon","params":{"# + params + "}}"
}

private let required =
  #""balloon_id":"\#(balloonID)","url":"data:;base64,e30=","app_name":"Example","summary":"Hi""#

private func makeServer(
  _ output: TestRPCOutput,
  bridge: @escaping (BridgeAction, [String: Any]) async throws -> [String: Any] = { _, _ in
    Issue.record("bridge must not be called")
    return [:]
  }
) throws -> RPCServer {
  RPCServer(
    store: try CommandTestDatabase.makeStoreForRPC(), verbose: false, output: output,
    invokeBridge: bridge)
}

@Test
func rpcSendBalloonMapsParamsAndShapesResult() async throws {
  let output = TestRPCOutput()
  let session = UUID().uuidString
  var captured: (action: BridgeAction, params: [String: Any])?
  let server = try makeServer(output) { action, params in
    captured = (action, params)
    return ["messageGuid": "balloon-guid", "sessionIdentifier": session]
  }
  await server.handleLineForTesting(
    request(
      #""chat_id":1,\#(required),"caption":"C","subcaption":"S","#
        + #""session_id":"\#(session)","replace_guid":"orig""#))

  #expect(captured?.action == .sendBalloon)
  let params = try #require(captured?.params)
  #expect(params["chatGuid"] as? String == "iMessage;+;chat123")
  #expect(params["balloonBundleID"] as? String == balloonID)
  #expect(params["url"] as? String == "data:;base64,e30=")
  #expect(params["appName"] as? String == "Example")
  #expect(params["summary"] as? String == "Hi")
  #expect(params["caption"] as? String == "C")
  #expect(params["subcaption"] as? String == "S")
  #expect(params["sessionIdentifier"] as? String == session)
  #expect(params["replaceMessageGuid"] as? String == "orig")
  let result = try #require(output.responses.first?["result"] as? [String: Any])
  #expect(result["chat_guid"] as? String == "iMessage;+;chat123")
  #expect(result["guid"] as? String == "balloon-guid")
  #expect(result["message_id"] as? String == "balloon-guid")
  #expect(result["session_id"] as? String == session)
}

@Test
func rpcSendBalloonSendsAppIconBytes() async throws {
  let icon = try BalloonIconFixture.image()
  var captured: [String: Any] = [:]
  let output = TestRPCOutput()
  let server = try makeServer(output) { _, params in
    captured = params
    return [:]
  }
  try await BalloonIconFixture.withFile(icon) { file in
    await server.handleLineForTesting(
      request(#""chat_id":1,\#(required),"app_icon":"\#(file.path)""#))
  }
  #expect(output.errors.isEmpty)
  #expect(captured["appIcon"] as? String == icon.base64EncodedString())
}

@Test
func rpcSendBalloonRefusesNonImageAppIcon() async throws {
  let output = TestRPCOutput()
  let server = try makeServer(output)
  try await BalloonIconFixture.withFile(Data("not an image".utf8)) { file in
    await server.handleLineForTesting(
      request(#""chat_id":1,\#(required),"app_icon":"\#(file.path)""#))
  }
  let error = try #require(output.errors.first?["error"] as? [String: Any])
  #expect(error["code"] as? Int == -32602)
  #expect((error["data"] as? String)?.contains("JPEG or PNG image") == true)
}

@Test
func rpcSendBalloonOmitsEmptyGUID() async throws {
  let output = TestRPCOutput()
  let server = try makeServer(output) { _, _ in ["messageGuid": ""] }
  await server.handleLineForTesting(request(#""chat_guid":"iMessage;-;x",\#(required)"#))
  let result = try #require(output.responses.first?["result"] as? [String: Any])
  #expect(result["guid"] == nil)
  #expect(result["message_id"] == nil)
}

@Test(arguments: [
  (
    #""chat_id":1,"balloon_id":"\#(ExtensionBalloonRequest.balloonIDPrefix)0000000000:"#
      + #"com.apple.messages.Polls","url":"data:,x","app_name":"Polls","summary":"Hi""#,
    "third-party extension"
  ),
  (#""chat_id":1,\#(required),"replace_guid":"orig""#, "replace needs the session"),
  (
    #""chat_id":1,\#(required),"session_id":"x","replace_guid":" ""#,
    "replace_guid must not be blank"
  ),
  (
    #""chat_id":1,"balloon_id":"\#(balloonID)","app_name":"Example","summary":"Hi""#,
    "url is required"
  ),
  (#""chat_id":1,\#(required),"sessionId":"x""#, "sessionId"),
  (#""chat_id":1,\#(required),"app_icon":" ""#, "app_icon must not be blank"),
  (#""chat_id":1,\#(required),"app_icon":1"#, "app_icon"),
  (
    #""chat_id":1,\#(required),"app_icon":"/nonexistent/icon.jpg""#,
    "app icon must be a readable file"
  ),
  (#""chat_id":1,\#(required),"image":"/tmp/a.png""#, "image"),
])
func rpcSendBalloonRefusesBeforeBridge(params: String, message: String) async throws {
  let output = TestRPCOutput()
  let server = try makeServer(output)
  await server.handleLineForTesting(request(params))
  let error = try #require(output.errors.first?["error"] as? [String: Any])
  #expect(error["code"] as? Int == -32602)
  #expect((error["data"] as? String)?.contains(message) == true)
}
