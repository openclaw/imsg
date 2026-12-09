import Commander
import Foundation
import IMsgCore
import IMsgRPC

enum SendMultipartCommand {
  static let spec = CommandSpec(
    name: "send-multipart",
    abstract: "Send a multi-part message",
    discussion: """
      Pass --parts as a JSON array (e.g., '[{"text":"hi"},{"text":"there"}]')
      or via --parts-file pointing at a .json file. Each part contains text or file.
      Parts keep their order in one message; file parts require the current bridge.
      """,
    signature: CommandSignatures.withRuntimeFlags(
      CommandSignature(
        options: CommandSignatures.baseOptions() + [
          .make(label: "chat", names: [.long("chat")], help: "chat guid"),
          .make(label: "parts", names: [.long("parts")], help: "JSON array of parts"),
          .make(
            label: "partsFile", names: [.long("parts-file")],
            help: "path to JSON file containing parts array"),
          .make(label: "effect", names: [.long("effect")], help: "expressive send id"),
          .make(label: "subject", names: [.long("subject")], help: "subject line"),
        ]
      )
    ),
    usageExamples: [
      "imsg send-multipart --chat 'iMessage;+;chat0000' --parts '[{\"text\":\"hi\"},{\"text\":\"world\"}]'"
    ]
  ) { values, runtime in
    try await run(values: values, runtime: runtime)
  }

  static func run(
    values: ParsedValues, runtime: RuntimeOptions,
    invokeBridge: @escaping BridgeInvoker = { action, params in
      try await IMsgBridgeClient.shared.invoke(action: action, params: params)
    },
    stageAttachment: @escaping AttachmentStager = MessageSender.stageAttachmentForMessagesApp
  ) async throws {
    guard let chat = values.option("chat"), !chat.isEmpty else {
      throw ParsedValuesError.missingOption("chat")
    }
    let partsRaw: String
    if let inline = values.option("parts"), !inline.isEmpty {
      partsRaw = inline
    } else if let path = values.option("partsFile"), !path.isEmpty {
      partsRaw = try String(contentsOfFile: path, encoding: .utf8)
    } else {
      throw ParsedValuesError.missingOption("parts")
    }
    guard
      let data = partsRaw.data(using: .utf8),
      let parts = try JSONSerialization.jsonObject(with: data) as? [[String: Any]]
    else {
      throw ParsedValuesError.invalidOption("parts")
    }
    let request = try MultipartMessageParts(parts)
    let prepared = try await request.prepared(invoke: invokeBridge, stage: stageAttachment)
    var params: [String: Any] = ["chatGuid": chat, "parts": prepared]
    if let effect = values.option("effect"), !effect.isEmpty {
      params["effectId"] = ExpressiveSendEffect.expand(effect)
    }
    if let subject = values.option("subject"), !subject.isEmpty { params["subject"] = subject }

    _ = try await BridgeOutput.invokeAndEmit(
      action: .sendMultipart, params: params, runtime: runtime, invokeBridge: invokeBridge
    ) { data in
      let guid = (data["messageGuid"] as? String) ?? ""
      let count = (data["parts_count"] as? Int) ?? 0
      return "send-multipart: \(count) parts queued (guid=\(guid))"
    }
  }
}

// MARK: - react (BB-style; complements existing AS-backed `react`)
