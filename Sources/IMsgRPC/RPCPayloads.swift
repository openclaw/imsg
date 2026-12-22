import Foundation
import IMsgCore

func messagePayload(
  message: Message,
  chatInfo: ChatInfo?,
  participants: [String],
  attachments: [AttachmentMeta],
  reactions: [Reaction],
  senderName: String? = nil,
  reactionSenderNames: [Int64: String] = [:]
) throws -> [String: Any] {
  let identifier = chatInfo?.identifier ?? ""
  let guid = chatInfo?.guid ?? ""
  let name = chatInfo?.name ?? ""
  let core = MessagePayload(
    message: message,
    attachments: attachments,
    reactions: reactions,
    senderName: senderName,
    reactionSenderNames: reactionSenderNames
  )
  var payload = try core.asDictionary()
  payload["chat_identifier"] = identifier
  payload["chat_guid"] = guid
  payload["chat_name"] = name
  payload["participants"] = participants
  payload["is_group"] = isGroupHandle(identifier: identifier, guid: guid)
  return payload
}

package func isGroupHandle(identifier: String, guid: String) -> Bool {
  return guid.contains(";+;") || identifier.contains(";+;")
}

let defaultRPCWatchDebounceInterval: TimeInterval = 0.5

func watchDebounceIntervalParam(_ params: RPCParameters) throws -> TimeInterval {
  guard let milliseconds = try params.integer("debounce_ms", aliases: ["debounceMs"])
  else {
    return defaultRPCWatchDebounceInterval
  }
  guard milliseconds >= 0 else {
    throw RPCError.invalidParams("debounce_ms must be a non-negative integer")
  }
  return Double(milliseconds) / 1000
}

struct RPCMessageOptions: Sendable {
  let includeEditHistory: Bool
  let includeAttachments: Bool
  let attachmentOptions: AttachmentQueryOptions

  init(_ params: RPCParameters) throws {
    includeEditHistory = try params.boolean("include_edit_history") ?? false
    includeAttachments = try params.boolean("attachments") ?? false
    attachmentOptions = AttachmentQueryOptions(
      convertUnsupported: try params.boolean("convert_attachments") ?? false)
  }

  func payloads(
    for messages: [Message], store: MessageStore, contacts: any ContactResolving
  ) throws -> [[String: Any]] {
    let reactions = try store.reactions(for: messages)
    let names = messageContactNames(for: messages, reactions: reactions, contacts: contacts)
    return try messages.map { message in
      try buildMessagePayload(
        store: store,
        message: message,
        includeAttachments: includeAttachments,
        includeReactions: true,
        includeEditHistory: includeEditHistory,
        prefetchedReactions: reactions[message.rowID] ?? [],
        attachmentOptions: attachmentOptions,
        contactName: { names[$0] }
      )
    }
  }
}

package func messageContactNames(
  for messages: [Message], reactions: [Int64: [Reaction]] = [:], contacts: any ContactResolving
) -> [String: String] {
  var handles = Set<String>()
  for message in messages {
    if !message.isFromMe { handles.insert(message.sender) }
    guard message.unsentAt == nil else { continue }
    for reaction in reactions[message.rowID] ?? [] where !reaction.isFromMe {
      handles.insert(reaction.sender)
    }
  }
  return handles.isEmpty ? [:] : contacts.displayNames(for: Array(handles))
}

package func buildMessagePayload(
  store: MessageStore,
  message: Message,
  includeAttachments: Bool,
  includeReactions: Bool,
  includeEditHistory: Bool = false,
  prefetchedAttachments: [AttachmentMeta]? = nil,
  prefetchedReactions: [Reaction]? = nil,
  attachmentOptions: AttachmentQueryOptions = .default,
  contactName: (String) -> String? = { _ in nil }
) throws -> [String: Any] {
  let chatInfo = try store.chatInfo(chatID: message.chatID)
  let participants = try store.participants(chatID: message.chatID)
  let attachments: [AttachmentMeta]
  if includeAttachments && message.unsentAt == nil {
    attachments =
      try prefetchedAttachments ?? store.attachments(for: message.rowID, options: attachmentOptions)
  } else {
    attachments = []
  }
  let reactions: [Reaction]
  if includeReactions && message.unsentAt == nil {
    reactions = try prefetchedReactions ?? store.reactions(for: message.rowID)
  } else {
    reactions = []
  }
  let senderName = message.isFromMe ? nil : contactName(message.sender)
  var reactionSenderNames: [Int64: String] = [:]
  for reaction in reactions where !reaction.isFromMe {
    if let name = contactName(reaction.sender) {
      reactionSenderNames[reaction.rowID] = name
    }
  }
  var payload = try messagePayload(
    message: message,
    chatInfo: chatInfo,
    participants: participants,
    attachments: attachments,
    reactions: reactions,
    senderName: senderName,
    reactionSenderNames: reactionSenderNames
  )
  if includeEditHistory, let history = try store.editHistory(for: message.rowID) {
    payload["edit_history"] = Dictionary(
      uniqueKeysWithValues: history.versionsByPart.map { (String($0.key), $0.value) })
    payload["unsent_parts"] = history.unsentParts
  }
  return payload
}
