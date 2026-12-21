import Foundation
import IMsgCore

extension RPCServer {
  func handleMessagesAfter(id: Any?, params: [String: Any]) async throws {
    let params = try RPCParameters(
      params,
      method: "messages.after",
      supportedKeys: [
        "since_rowid",
        "chat_id",
        "limit",
        "attachments",
        "convert_attachments", "include_edit_history",
        "include_reactions",
      ]
    )

    guard let sinceRowID = try params.int64("since_rowid"), sinceRowID >= 0 else {
      throw RPCError.invalidParams("since_rowid must be a non-negative integer")
    }

    let chatID: Int64?
    if params.contains("chat_id") {
      guard let parsed = try params.int64("chat_id"), parsed > 0 else {
        throw RPCError.invalidParams("chat_id must be a positive integer")
      }
      chatID = parsed
    } else {
      chatID = nil
    }

    let limit: Int
    if params.contains("limit") {
      guard let parsed = try params.integer("limit"), (1...500).contains(parsed) else {
        throw RPCError.invalidParams("limit must be an integer between 1 and 500")
      }
      limit = parsed
    } else {
      limit = 100
    }

    let options = try RPCMessageOptions(params)
    let database = try await databaseResources.require()
    let store = database.store
    let page = try store.messagesAfterPage(
      afterRowID: sinceRowID,
      chatID: chatID,
      limit: limit,
      includeReactions: try params.boolean("include_reactions") ?? false
    )
    let payloads = try options.payloads(for: page.messages, store: store, contacts: contactResolver)
    respond(
      id: id,
      result: [
        "messages": payloads,
        "next_rowid": page.nextRowID,
        "has_more": page.hasMore,
      ]
    )
  }
}
