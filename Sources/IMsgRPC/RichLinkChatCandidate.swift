import IMsgCore

package func isRichLinkChatCandidate(_ info: ChatInfo) -> Bool {
  // Unified any; chats can retain a stale SMS service in chat.db. The helper
  // checks the resolved live account and rejects non-iMessage rich links.
  let guid = info.guid.lowercased()
  let service = info.service.lowercased()
  return guid.hasPrefix("any;-;") || guid.hasPrefix("any;+;")
    || service == "imessage" || service == "imessagelite"
}
