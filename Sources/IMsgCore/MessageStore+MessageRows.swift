import Foundation

struct MessageRowColumns {
  static let balloonBundleID = "balloon_bundle_id"
  static let payloadData = "payload_data"
  static let messageSummaryInfo = "message_summary_info"

  let rowID: String
  let chatID: String?
  let handleID: String
  let sender: String
  let text: String
  let date: String
  let isFromMe: String
  let service: String
  let isAudioMessage: String
  let destinationCallerID: String
  let guid: String
  let associatedGUID: String
  let associatedType: String
  let associatedEmoji: String
  let attachments: String
  let body: String
  let threadOriginatorGUID: String
  let threadOriginatorPart: String
  let balloonBundleID: String
  let payloadData: String
  let messageSummaryInfo: String
  let isRead: String
  let dateEdited: String
  let dateRetracted: String
  let dateRead: String

  static func message(chatID: String?) -> MessageRowColumns {
    MessageRowColumns(
      rowID: "message_rowid",
      chatID: chatID,
      handleID: "handle_id",
      sender: "sender",
      text: "text",
      date: "date",
      isFromMe: "is_from_me",
      service: "service",
      isAudioMessage: "is_audio_message",
      destinationCallerID: "destination_caller_id",
      guid: "guid",
      associatedGUID: "associated_guid",
      associatedType: "associated_type",
      associatedEmoji: "associated_emoji",
      attachments: "attachments",
      body: "body",
      threadOriginatorGUID: "thread_originator_guid",
      threadOriginatorPart: "thread_originator_part",
      balloonBundleID: MessageRowColumns.balloonBundleID,
      payloadData: MessageRowColumns.payloadData,
      messageSummaryInfo: MessageRowColumns.messageSummaryInfo,
      isRead: "is_read",
      dateEdited: "date_edited",
      dateRetracted: "date_retracted",
      dateRead: "date_read"
    )
  }
}

struct DecodedMessageRow {
  let rowID: Int64
  let chatID: Int64
  let handleID: Int64?
  let sender: String
  let text: String
  let date: Date
  let isFromMe: Bool
  let service: String
  let destinationCallerID: String
  let guid: String
  let associatedGUID: String
  let associatedType: Int?
  let associatedEmoji: String
  let attachments: Int
  let threadOriginatorGUID: String
  let threadOriginatorPart: String
  let balloonBundleID: String
  let poll: MessagePollEvent?
  let isRead: Bool?
  let editedAt: Date?
  let unsentAt: Date?
  let dateRead: Date?
  let itemType: Int?
  let groupTitle: Message.GroupTitle?
}

struct PollOptionTextCache {
  var optionsByPollGUID: [String: [String: String]] = [:]
  var missingPollGUIDs = Set<String>()
}

struct MessagesAfterBatch {
  let messages: [Message]
  let maxScannedRowID: Int64
}

struct MessageRowSelection {
  // ROWID cursors represent physical messages, even when a row belongs to multiple chats.
  static let canonicalChatID =
    "(SELECT MIN(chat_id) FROM chat_message_join WHERE message_id = m.ROWID)"
  static let scopedChatJoin = "JOIN chat_message_join cmj ON m.ROWID = cmj.message_id"

  let selectList: String
  let columns: MessageRowColumns

  init(store: MessageStore, chatIDColumn: String? = nil) {
    let columns = MessageRowColumns.message(chatID: chatIDColumn == nil ? nil : "chat_id")
    let schema = store.schema
    let itemTypeColumn = schema.hasItemTypeColumn ? "m.item_type" : "NULL"
    let groupTitleColumn = schema.hasGroupTitleColumn ? "m.group_title" : "NULL"
    let bodyColumn = schema.hasAttributedBody ? "m.attributedBody" : "NULL"
    let guidColumn = schema.hasReactionColumns ? "m.guid" : "NULL"
    let associatedGuidColumn = schema.hasReactionColumns ? "m.associated_message_guid" : "NULL"
    let associatedTypeColumn = schema.hasReactionColumns ? "m.associated_message_type" : "NULL"
    let associatedEmojiColumn =
      schema.hasAssociatedMessageEmojiColumn ? "m.associated_message_emoji" : "NULL"
    let destinationCallerColumn =
      schema.hasDestinationCallerID ? "m.destination_caller_id" : "NULL"
    let audioMessageColumn = schema.hasAudioMessageColumn ? "m.is_audio_message" : "0"
    let threadOriginatorColumn =
      schema.hasThreadOriginatorGUIDColumn ? "m.thread_originator_guid" : "NULL"
    let threadOriginatorPartColumn =
      schema.hasThreadOriginatorPartColumn ? "m.thread_originator_part" : "NULL"
    let balloonColumn = schema.hasBalloonBundleIDColumn ? "m.balloon_bundle_id" : "NULL"
    let pollCandidatePredicate = Self.pollCandidatePredicate(schema: schema)
    let payloadDataColumn =
      schema.hasPayloadDataColumn
      ? "CASE WHEN \(pollCandidatePredicate) THEN m.payload_data ELSE NULL END" : "NULL"
    // Edited rows need it for retracted parts.
    let summaryInfoPredicate =
      schema.hasDateEditedColumn
      ? "(\(pollCandidatePredicate) OR m.date_edited > 0)" : pollCandidatePredicate
    let summaryInfoColumn =
      schema.hasMessageSummaryInfoColumn
      ? "CASE WHEN \(summaryInfoPredicate) THEN m.message_summary_info ELSE NULL END" : "NULL"
    let isReadColumn = schema.hasIsReadColumn ? "m.is_read" : "NULL"
    let dateReadColumn = schema.hasDateReadColumn ? "m.date_read" : "NULL"
    let dateEditedColumn = schema.hasDateEditedColumn ? "m.date_edited" : "NULL"
    let dateRetractedColumn = schema.hasDateRetractedColumn ? "m.date_retracted" : "NULL"
    let chatColumn = chatIDColumn.map { ", \($0) AS chat_id" } ?? ""

    let selectList = """
      m.ROWID AS \(columns.rowID)\(chatColumn), m.handle_id AS \(columns.handleID),
             h.id AS \(columns.sender), IFNULL(m.text, '') AS \(columns.text),
             m.date AS \(columns.date), m.is_from_me AS \(columns.isFromMe),
             m.service AS \(columns.service),
             \(audioMessageColumn) AS \(columns.isAudioMessage),
             \(destinationCallerColumn) AS \(columns.destinationCallerID),
             \(guidColumn) AS \(columns.guid), \(associatedGuidColumn) AS \(columns.associatedGUID),
             \(associatedTypeColumn) AS \(columns.associatedType),
             \(associatedEmojiColumn) AS \(columns.associatedEmoji),
             (SELECT COUNT(*) FROM message_attachment_join maj WHERE maj.message_id = m.ROWID) AS \(columns.attachments),
             \(itemTypeColumn) AS item_type, \(groupTitleColumn) AS group_title,
             \(bodyColumn) AS \(columns.body),
             \(threadOriginatorColumn) AS \(columns.threadOriginatorGUID),
             \(threadOriginatorPartColumn) AS \(columns.threadOriginatorPart),
             \(balloonColumn) AS \(columns.balloonBundleID),
             \(payloadDataColumn) AS \(columns.payloadData),
             \(summaryInfoColumn) AS \(columns.messageSummaryInfo),
             \(isReadColumn) AS \(columns.isRead),
             \(dateEditedColumn) AS \(columns.dateEdited),
             \(dateRetractedColumn) AS \(columns.dateRetracted),
             \(dateReadColumn) AS \(columns.dateRead)
      """
    self.selectList = selectList
    self.columns = columns
  }

  private static func pollCandidatePredicate(schema: MessageStoreSchema) -> String {
    let pollBundle = sqlStringLiteral(MessagePollDecoder.pollsBundleIdentifier)
    let pollBalloonPredicate =
      schema.hasBalloonBundleIDColumn
      ? "(m.balloon_bundle_id = \(pollBundle) OR m.balloon_bundle_id LIKE '%:' || \(pollBundle))"
      : "0"
    let votePredicate =
      schema.hasReactionColumns
      ? "m.associated_message_type = \(MessagePollDecoder.voteAssociatedMessageType)"
      : "0"
    return "(\(pollBalloonPredicate) OR \(votePredicate))"
  }

  private static func sqlStringLiteral(_ value: String) -> String {
    "'\(value.replacingOccurrences(of: "'", with: "''"))'"
  }
}
