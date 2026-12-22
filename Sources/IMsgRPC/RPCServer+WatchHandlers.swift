import Foundation
import IMsgCore

extension RPCServer {
  func handleWatchSubscribe(id: Any?, params: [String: Any]) async throws {
    let params = try RPCParameters(
      params,
      method: "watch.subscribe",
      supportedKeys: [
        "chat_id", "since_rowid", "participants", "start", "end", "attachments",
        "convert_attachments", "include_edit_history", "include_reactions", "debounce_ms",
        "debounceMs",
        "buffer_limit", "bufferLimit",
      ]
    )
    let chatID = try params.int64("chat_id")
    if let chatID, chatID <= 0 {
      throw RPCError.invalidParams("chat_id must be a positive integer")
    }
    let sinceRowID = try params.int64("since_rowid")
    let participants = try params.stringArray("participants") ?? []
    let startISO = try params.string("start")
    let endISO = try params.string("end")
    let options = try RPCMessageOptions(params)
    let includeReactions = try params.boolean("include_reactions") ?? false
    let debounceInterval = try watchDebounceIntervalParam(params)
    let bufferLimit = try params.integer("buffer_limit", aliases: ["bufferLimit"]) ?? 256
    guard (1...4096).contains(bufferLimit) else {
      throw RPCError.invalidParams("buffer_limit must be an integer between 1 and 4096")
    }
    let filter = try MessageFilter.fromISO(
      participants: participants,
      startISO: startISO,
      endISO: endISO
    )
    let config = MessageWatcherConfiguration(
      debounceInterval: debounceInterval,
      bufferLimit: bufferLimit,
      includeReactions: includeReactions,
      attachmentWaitTimeout: options.includeAttachments ? 15 : 0
    )
    let database = try await databaseResources.require()
    try await startSubscription(id: id, result: ["buffer_limit": bufferLimit]) {
      [watchStreamProvider, output, contacts = contactResolver.cached] subID in
      do {
        for try await message in watchStreamProvider(
          database.watcher, chatID, sinceRowID, config, filter
        ) {
          try Task.checkCancellation()
          let payload = try buildMessagePayload(
            store: database.store,
            message: message,
            includeAttachments: options.includeAttachments,
            includeReactions: includeReactions,
            includeEditHistory: options.includeEditHistory,
            attachmentOptions: options.attachmentOptions,
            contactName: contacts.displayName(for:)
          )
          output.sendNotification(
            method: "message",
            params: ["subscription": subID, "message": payload]
          )
        }
      } catch is CancellationError {
        return
      } catch let overflow as MessageWatcherOverflowError {
        output.sendNotification(
          method: "watch.overflow",
          params: [
            "subscription": subID,
            "resume_after_rowid": overflow.resumeAfterRowID,
            "reason": "buffer_limit_exceeded",
            "terminal": true,
          ]
        )
      } catch {
        if !Task.isCancelled {
          output.sendNotification(
            method: "error",
            params: [
              "subscription": subID,
              "error": ["message": String(describing: error)],
            ]
          )
        }
      }
    }
  }

  func handleWatchUnsubscribe(id: Any?, params: [String: Any]) async throws {
    let params = try RPCParameters(
      params, method: "watch.unsubscribe", supportedKeys: ["subscription"])
    guard let subID = try params.integer("subscription") else {
      throw RPCError.invalidParams("subscription is required")
    }
    guard subID > 0 else {
      throw RPCError.invalidParams("subscription must be a positive integer")
    }
    await subscriptions.cancel(subID)
    // Awaiting the task makes this response the final output for the subscription.
    respond(id: id, result: ["ok": true])
  }
}
