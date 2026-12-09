import Foundation
import IMsgCore

package struct MultipartMessageParts {
  package let parts: [[String: Any]]
  package let hasFiles: Bool
  package let hasMentions: Bool

  package init(_ rawParts: [[String: Any]]) throws {
    guard !rawParts.isEmpty, rawParts.count <= 20 else {
      throw RPCError.invalidParams("parts must contain between 1 and 20 parts")
    }
    var parts: [[String: Any]] = []
    var hasFiles = false
    var hasMentions = false
    for (index, raw) in rawParts.enumerated() {
      let context = "send.multipart parts[\(index)]"
      let part = try RPCParameters(
        raw, method: context,
        supportedKeys: ["text", "file", "text_formatting", "textFormatting", "mentions"])
      guard raw.keys.contains("text") != raw.keys.contains("file") else {
        throw RPCError.invalidParams("parts[\(index)] must contain exactly one of text or file")
      }
      if raw.keys.contains("file") {
        guard let path = try part.string("file"), !path.isEmpty else {
          throw RPCError.invalidParams("parts[\(index)].file must be a non-empty string")
        }
        guard raw.keys.allSatisfy({ $0 == "file" }) else {
          throw RPCError.invalidParams("file parts cannot include text formatting or mentions")
        }
        parts.append(["filePath": path])
        hasFiles = true
      } else {
        guard let text = try part.string("text"), !text.isEmpty else {
          throw RPCError.invalidParams("parts[\(index)].text must be a non-empty string")
        }
        var value: [String: Any] = ["text": text]
        if let formatting = try part.objectArray("text_formatting", aliases: ["textFormatting"]) {
          value["textFormatting"] = formatting
        }
        let mentions = try rpcMentionRanges(
          part.objectArray("mentions") ?? [], text: text, name: "parts[\(index)].mentions")
        if !mentions.isEmpty {
          value["mentions"] = mentions
          hasMentions = true
        }
        parts.append(value)
      }
    }
    self.parts = parts
    self.hasFiles = hasFiles
    self.hasMentions = hasMentions
  }

  package func prepared(
    invoke: BridgeInvoker, stage: AttachmentStager
  ) async throws -> [[String: Any]] {
    if hasFiles || hasMentions {
      let status: [String: Any]
      do {
        status = try await invoke(.status, [:])
      } catch {
        throw DeliveryFailure(
          disposition: .notStarted, transport: .bridgeV2,
          operation: BridgeAction.sendMultipart.rawValue,
          detail: "Bridge capability inspection failed before the send was published.")
      }
      if hasFiles { try requireMultipartAttachmentCapability(status) }
      if hasMentions, !bridgeSupportsMentions(status) {
        throw RPCError.internalError(
          "running bridge does not support mentions; restart Messages with the current imsg bridge")
      }
    }
    do { return try staged(using: stage) } catch {
      throw DeliveryFailure(
        disposition: .notStarted, transport: .bridgeV2,
        operation: BridgeAction.sendMultipart.rawValue,
        detail: "Multipart attachment preparation failed: \(error.localizedDescription)")
    }
  }

  package func staged(using stage: (String) throws -> String) throws -> [[String: Any]] {
    try parts.map { part in
      guard let path = part["filePath"] as? String else { return part }
      return ["filePath": try stage(path)]
    }
  }
}

func requireMultipartAttachmentCapability(_ status: [String: Any]) throws {
  guard status["multipart_attachments"] as? Bool == true else {
    throw DeliveryFailure(
      disposition: .notStarted, transport: .bridgeV2,
      operation: BridgeAction.sendMultipart.rawValue,
      detail:
        "running bridge does not support multipart attachments; restart Messages with the current imsg bridge"
    )
  }
}
