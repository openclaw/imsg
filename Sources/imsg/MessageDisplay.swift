import IMsgCore
import IMsgRPC

func writeMessageText(
  _ message: Message,
  store: MessageStore,
  contactName: (String) -> String?,
  showEditHistory: Bool,
  showAttachments: Bool,
  attachmentOptions: AttachmentQueryOptions
) throws {
  let direction = message.isFromMe ? "sent" : "recv"
  let timestamp = CLIISO8601.format(message.date)
  let sender =
    message.isFromMe
    ? message.sender : (contactName(message.sender) ?? message.sender)
  if message.isReaction, let reactionType = message.reactionType {
    let action = (message.isReactionAdd ?? true) ? "added" : "removed"
    let targetGUID = message.reactedToGUID ?? "unknown"
    StdoutWriter.writeLine(
      "\(timestamp) [\(direction)] \(sender) \(action) \(reactionType.emoji) reaction to \(targetGUID)"
    )
    return
  }
  let content =
    groupRenameDisplayText(message)
    ?? message.poll.map { pollDisplayText(for: $0) } ?? message.text
  let body =
    message.unsentAt != nil
    ? "[unsent]"
    : message.editedAt != nil ? "[edited] " + content : content
  let prefix = "\(timestamp) [\(direction)] \(sender): "
  if message.groupTitle != nil || message.poll != nil {
    StdoutWriter.writeLine(prefix + body)
  } else {
    StdoutWriter.writeBlock(body, prefix: prefix)
  }
  if showEditHistory, let history = try store.editHistory(for: message.rowID) {
    for line in editHistoryDisplayLines(history) { StdoutWriter.writeBlock(line) }
  }
  if message.attachmentsCount > 0 {
    if showAttachments {
      let metas = try store.attachments(for: message.rowID, options: attachmentOptions)
      for meta in metas {
        StdoutWriter.writeLine(attachmentMetadataLine(for: meta))
      }
    } else {
      StdoutWriter.writeLine(
        "  (\(message.attachmentsCount) attachment\(pluralSuffix(for: message.attachmentsCount)))"
      )
    }
  }
}

func groupRenameDisplayText(_ message: Message) -> String? {
  switch message.groupTitle {
  case .named(let name): return "[group named \"\(name)\"]"
  case .removed: return "[group name removed]"
  case nil: return nil
  }
}

func editHistoryDisplayLines(_ history: MessageEditHistory) -> [String] {
  var lines: [String] = []
  for part in history.versionsByPart.keys.sorted() {
    for (version, text) in (history.versionsByPart[part] ?? []).enumerated() {
      lines.append("  part \(part), version \(version + 1): \(text)")
    }
  }
  if !history.unsentParts.isEmpty {
    lines.append("  unsent parts: " + history.unsentParts.map(String.init).joined(separator: ", "))
  }
  return lines
}
