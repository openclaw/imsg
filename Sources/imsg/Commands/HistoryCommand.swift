import Commander
import Foundation
import IMsgCore
import IMsgRPC

enum HistoryCommand {
  static let spec = CommandSpec(
    name: "history",
    abstract: "Show recent messages for a chat",
    discussion: nil,
    signature: CommandSignatures.withRuntimeFlags(
      CommandSignature(
        options: CommandSignatures.baseOptions() + [
          .make(label: "chatID", names: [.long("chat-id")], help: "chat rowid from 'imsg chats'"),
          .make(label: "limit", names: [.long("limit")], help: "Number of messages to show"),
        ] + CommandSignatures.messageFilterOptions,
        flags: [
          .make(
            label: "editHistory", names: [.long("edit-history")],
            help: "Include stored edit versions and withdrawn part indices"),
          .make(
            label: "noContacts", names: [.long("no-contacts")],
            help: "Skip Contacts lookups and return raw handles"),
        ] + CommandSignatures.attachmentFlags
      )
    ),
    usageExamples: [
      "imsg history --chat-id 1 --limit 10 --attachments",
      "imsg history --chat-id 1 --start 2025-01-01T00:00:00Z --json",
    ]
  ) { values, runtime in
    try await run(values: values, runtime: runtime)
  }

  static func run(
    values: ParsedValues,
    runtime: RuntimeOptions,
    contactResolverFactory: @escaping () async -> any ContactResolving = {
      await ContactResolver.create(accessPolicy: .skipIfNotDetermined)
    }
  ) async throws {
    guard let chatID = try values.optionChatID() else {
      throw ParsedValuesError.missingOption("chat-id")
    }
    let dbPath = values.option("db") ?? MessageStore.defaultPath
    let limit = try values.optionInt("limit", minimum: 1) ?? 50
    let showAttachments = values.flag("attachments")
    let attachmentOptions = AttachmentQueryOptions(
      convertUnsupported: values.flag("convertAttachments"))
    let filter = try values.messageFilter()

    let store = try MessageStore(path: dbPath)
    let filtered = try store.messages(chatID: chatID, limit: limit, filter: filter)
    let contacts: any ContactResolving =
      values.flag("noContacts") ? NoOpContactResolver() : await contactResolverFactory()

    if runtime.jsonOutput {
      let attachmentsByMessageID = try store.attachments(
        for: filtered.filter { $0.unsentAt == nil }.map(\.rowID),
        options: attachmentOptions
      )
      let reactionsByMessageID = try store.reactions(for: filtered)
      let names = messageContactNames(
        for: filtered, reactions: reactionsByMessageID, contacts: contacts)
      for message in filtered {
        let payload = try buildMessagePayload(
          store: store,
          message: message,
          includeAttachments: true,
          includeReactions: true,
          includeEditHistory: values.flag("editHistory"),
          prefetchedAttachments: attachmentsByMessageID[message.rowID] ?? [],
          prefetchedReactions: reactionsByMessageID[message.rowID] ?? [],
          attachmentOptions: attachmentOptions,
          contactName: { names[$0] }
        )
        try JSONLines.printObject(payload)
      }
      return
    }

    let names = messageContactNames(for: filtered, contacts: contacts)
    for message in filtered {
      try writeMessageText(
        message, store: store, contactName: { names[$0] },
        showEditHistory: values.flag("editHistory"),
        showAttachments: showAttachments, attachmentOptions: attachmentOptions)
    }
  }
}
