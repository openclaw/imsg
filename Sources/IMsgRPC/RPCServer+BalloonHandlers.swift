import Foundation
import IMsgCore

extension RPCServer {
  func handleSendBalloon(params: [String: Any], id: Any?) async throws {
    let params = try RPCParameters(
      params,
      method: "send.balloon",
      supportedKeys: RPCParameterKeys.combining(
        RPCParameterKeys.chatTarget,
        [
          "balloon_id", "url", "app_name", "summary", "caption", "subcaption", "session_id",
          "replace_guid", "app_icon",
        ])
    )
    func required(_ key: String) throws -> String {
      let value = try params.string(key)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      guard !value.isEmpty else { throw RPCError.invalidParams("\(key) is required") }
      return value
    }
    func optional(_ key: String) throws -> String? {
      try ExtensionBalloonRequest.optional(params.string(key), name: key)
    }
    do {
      let request = ExtensionBalloonRequest(
        balloonID: try required("balloon_id"),
        url: try required("url"),
        appName: try required("app_name"),
        summary: try required("summary"),
        caption: try optional("caption"),
        subcaption: try optional("subcaption"),
        sessionID: try optional("session_id"),
        replaceGUID: try optional("replace_guid"),
        appIcon: try optional("app_icon").map(ExtensionBalloonRequest.loadAppIcon)
      )
      try request.validate()
      let chatGUID = try await resolveChatGUIDParam(params)
      let data = try await invokeBridge(
        action: .sendBalloon, params: request.bridgeParams(chatGUID: chatGUID))
      var result: [String: Any] = ["ok": true, "chat_guid": chatGUID]
      if let guid = data["messageGuid"] as? String, !guid.isEmpty {
        result["guid"] = guid
        result["message_id"] = guid
      }
      if let session = data["sessionIdentifier"] as? String, !session.isEmpty {
        result["session_id"] = session
      }
      respond(id: id, result: result)
    } catch let error as ExtensionBalloonRequest.ValidationError {
      throw RPCError.invalidParams(error.description)
    }
  }
}
