import Commander
import Foundation
import IMsgCore
import IMsgRPC

enum BalloonCommand {
  static let spec = CommandSpec(
    name: "send-balloon",
    abstract: "Send a balloon for a third-party iMessage app extension",
    discussion: """
      Requires `imsg launch` (SIP-disabled, dylib injected). `--balloon-id` is
      `com.apple.messages.MSMessageExtensionBalloonPlugin:<TEAMID>:<bundle id>`.
      The extension reads `--url` from `MSMessage.url`. Recipients without the
      extension see `--summary`.

      To update a balloon in place, pass the `--session` it was sent with and
      `--replace <guid>`. Apple's extensions are refused; use `imsg poll` for
      polls.
      """,
    signature: CommandSignatures.withRuntimeFlags(
      CommandSignature(
        options: CommandSignatures.baseOptions() + [
          .make(label: "chat", names: [.long("chat")], help: "chat guid or identifier"),
          .make(label: "chatID", names: [.long("chat-id")], help: "chat rowid"),
          .make(
            label: "balloonId", names: [.long("balloon-id")],
            help: "com.apple.messages.MSMessageExtensionBalloonPlugin:<TEAMID>:<bundle id>"),
          .make(label: "url", names: [.long("url")], help: "data: or https: URL"),
          .make(
            label: "urlFile", names: [.long("url-file")],
            help: "read --url from a file, for long data: URLs"),
          .make(label: "appName", names: [.long("app-name")], help: "app name on the balloon"),
          .make(
            label: "summary", names: [.long("summary")],
            help: "text for notifications and devices without the extension"),
          .make(
            label: "caption", names: [.long("caption")],
            help: "caption on the balloon (defaults to --summary)"),
          .make(label: "subcaption", names: [.long("subcaption")], help: "line under the caption"),
          .make(label: "session", names: [.long("session")], help: "session UUID to reuse"),
          .make(
            label: "replace", names: [.long("replace")],
            help: "guid of the balloon to update in place (needs --session)"),
          .make(
            label: "appIcon", names: [.long("app-icon")],
            help: "4:3 JPEG or PNG file for the app icon (16 KB and 1024x1024 at most)"),
        ]
      )
    ),
    usageExamples: [
      "imsg send-balloon --chat-id 42 --balloon-id BALLOON_ID --url-file payload.url"
        + " --app-name Example --summary 'Approve the import?'",
      "imsg send-balloon --chat-id 42 --balloon-id BALLOON_ID --url-file payload2.url"
        + " --app-name Example --summary Approved --session SESSION_UUID --replace BALLOON_GUID",
    ]
  ) { values, runtime in
    try await run(values: values, runtime: runtime)
  }

  static func run(
    values: ParsedValues,
    runtime: RuntimeOptions,
    storeFactory: @escaping (String) throws -> MessageStore = { try MessageStore(path: $0) },
    invokeBridge: @escaping (BridgeAction, [String: Any]) async throws -> [String: Any] = {
      action, params in
      try await IMsgBridgeClient.shared.invoke(action: action, params: params)
    }
  ) async throws {
    if values.option("url") != nil, values.option("urlFile") != nil {
      throw ExtensionBalloonRequest.ValidationError.urlAndURLFile
    }
    let chat = try resolveChatGUID(values: values, storeFactory: storeFactory)
    let url =
      try values.option("urlFile").map {
        try String(contentsOfFile: ($0 as NSString).expandingTildeInPath, encoding: .utf8)
      } ?? values.option("url")
    let request = ExtensionBalloonRequest(
      balloonID: try required(values.option("balloonId"), flag: "balloon-id"),
      url: try required(url, flag: "url"),
      appName: try required(values.option("appName"), flag: "app-name"),
      summary: try required(values.option("summary"), flag: "summary"),
      caption: try ExtensionBalloonRequest.optional(values.option("caption"), name: "--caption"),
      subcaption: try ExtensionBalloonRequest.optional(
        values.option("subcaption"), name: "--subcaption"),
      sessionID: try ExtensionBalloonRequest.optional(values.option("session"), name: "--session"),
      replaceGUID: try ExtensionBalloonRequest.optional(
        values.option("replace"), name: "--replace"),
      appIcon: try ExtensionBalloonRequest.optional(
        values.option("appIcon"), name: "--app-icon"
      ).map(ExtensionBalloonRequest.loadAppIcon)
    )
    try request.validate()

    _ = try await BridgeOutput.invokeAndEmit(
      action: .sendBalloon,
      params: request.bridgeParams(chatGUID: chat),
      runtime: runtime,
      invokeBridge: invokeBridge
    ) { data in
      let guid = (data["messageGuid"] as? String) ?? ""
      let session = (data["sessionIdentifier"] as? String).map { " session=\($0)" } ?? ""
      return guid.isEmpty ? "balloon: queued\(session)" : "balloon: sent (guid=\(guid))\(session)"
    }
  }

  private static func resolveChatGUID(
    values: ParsedValues,
    storeFactory: (String) throws -> MessageStore
  ) throws -> String {
    let chat = values.option("chat")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let chatID = try values.optionChatID()
    if !chat.isEmpty, chatID != nil { throw ParsedValuesError.invalidOption("chat-id") }
    guard let chatID else { return try required(chat, flag: "chat") }
    let store = try storeFactory(values.option("db") ?? MessageStore.defaultPath)
    guard let info = try store.chatInfo(chatID: chatID) else {
      throw IMsgError.chatNotFound(chatID: chatID)
    }
    return info.guid.isEmpty ? info.identifier : info.guid
  }

  private static func required(_ value: String?, flag: String) throws -> String {
    let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !trimmed.isEmpty else { throw ParsedValuesError.missingOption(flag) }
    return trimmed
  }
}
