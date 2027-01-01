import Foundation
import SQLite

extension MessageStore {
  private static let bulkQueryBatchSize = 500
  static let associatedMessageReferencesSQL = """
    SELECT ROWID AS reaction_rowid, associated_message_guid
    FROM message
    WHERE associated_message_guid > ''
    """

  public func attachments(
    for messageIDs: [Int64],
    options: AttachmentQueryOptions = .default
  ) throws -> [Int64: [AttachmentMeta]] {
    let uniqueIDs = Array(Set(messageIDs)).sorted()
    guard !uniqueIDs.isEmpty else { return [:] }

    var metasByMessageID: [Int64: [AttachmentMeta]] = [:]
    for start in stride(from: 0, to: uniqueIDs.count, by: Self.bulkQueryBatchSize) {
      let end = min(start + Self.bulkQueryBatchSize, uniqueIDs.count)
      let batch = Array(uniqueIDs[start..<end])
      let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
      let sql = """
        SELECT maj.message_id AS message_id, a.filename AS filename,
               a.transfer_name AS transfer_name, a.uti AS uti, a.mime_type AS mime_type,
               a.total_bytes AS total_bytes, a.is_sticker AS is_sticker
        FROM message_attachment_join maj
        JOIN attachment a ON a.ROWID = maj.attachment_id
        WHERE maj.message_id IN (\(placeholders))
        ORDER BY maj.message_id ASC
        """
      let bindings: [Binding?] = batch.map { $0 }
      try withConnection { db in
        let rows = try db.prepareRowIterator(sql, bindings: bindings)
        while let row = try rows.failableNext() {
          let messageID = try int64Value(row, "message_id") ?? 0
          let filename = try stringValue(row, "filename")
          let transferName = try stringValue(row, "transfer_name")
          let uti = try stringValue(row, "uti")
          let mimeType = try stringValue(row, "mime_type")
          let totalBytes = try int64Value(row, "total_bytes") ?? 0
          let isSticker = try boolValue(row, "is_sticker")
          metasByMessageID[messageID, default: []].append(
            AttachmentResolver.metadata(
              filename: filename,
              transferName: transferName,
              uti: uti,
              mimeType: mimeType,
              totalBytes: totalBytes,
              isSticker: isSticker,
              options: options
            ))
        }
      }
    }
    return metasByMessageID
  }

  public func reactions(for messages: [Message]) throws -> [Int64: [Reaction]] {
    guard schema.hasReactionColumns else { return [:] }

    var messageIDByGUID: [String: Int64] = [:]
    for message in messages where !message.guid.isEmpty {
      messageIDByGUID[message.guid.lowercased()] = message.rowID
    }
    guard !messageIDByGUID.isEmpty else { return [:] }

    var reactionsByMessageID: [Int64: [Reaction]] = [:]
    var matchedRows: [ReactionRow] = []
    let bodyColumn = schema.hasAttributedBody ? "r.attributedBody" : "NULL"
    let destinationCallerColumn = schema.hasDestinationCallerID ? "r.destination_caller_id" : "NULL"
    let emojiColumn = schema.hasAssociatedMessageEmojiColumn ? "r.associated_message_emoji" : "NULL"
    let selectSQL = """
      SELECT r.ROWID AS reaction_rowid, r.associated_message_type AS associated_message_type,
             h.id AS sender, r.is_from_me AS is_from_me, r.date AS date,
             IFNULL(r.text, '') AS text,
             \(destinationCallerColumn) AS destination_caller_id, \(bodyColumn) AS body,
             \(emojiColumn) AS associated_emoji
      FROM message r
      LEFT JOIN handle h ON r.handle_id = h.ROWID
      WHERE \(reactionPredicate("r.associated_message_type"))
      """

    try withConnection { db in
      try db.transaction(.deferred) {
        var messageIDByReactionID: [Int64: Int64] = [:]
        let references = try db.prepareRowIterator(Self.associatedMessageReferencesSQL)
        while let row = try references.failableNext() {
          let associatedGUID = try stringValue(row, "associated_message_guid")
          let baseGUID = normalizeAssociatedGUID(associatedGUID).lowercased()
          guard let messageID = messageIDByGUID[baseGUID],
            let rowID = try int64Value(row, "reaction_rowid")
          else { continue }
          messageIDByReactionID[rowID] = messageID
        }
        let reactionIDs = messageIDByReactionID.keys.sorted()
        for start in stride(from: 0, to: reactionIDs.count, by: Self.bulkQueryBatchSize) {
          let batch = reactionIDs[start..<min(start + Self.bulkQueryBatchSize, reactionIDs.count)]
          let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
          let rows = try db.prepareRowIterator(
            "\(selectSQL) AND r.ROWID IN (\(placeholders))", bindings: batch.map { $0 })
          while let row = try rows.failableNext() {
            guard let rowID = try int64Value(row, "reaction_rowid"),
              let messageID = messageIDByReactionID[rowID]
            else { continue }
            matchedRows.append(try decodeReactionRow(row, messageID: messageID))
          }
        }
      }
    }
    matchedRows.sort {
      $0.timestamp == $1.timestamp ? $0.rowID < $1.rowID : $0.timestamp < $1.timestamp
    }
    for row in matchedRows {
      applyReactionRow(row, to: &reactionsByMessageID[row.messageID, default: []])
    }
    return reactionsByMessageID
  }
}
