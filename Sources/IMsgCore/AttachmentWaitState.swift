import Foundation

struct AttachmentWaitState {
  private var attachmentDeadlines: [Int64: ContinuousClock.Instant] = [:]

  mutating func shouldWait(for message: Message, store: MessageStore, timeout: TimeInterval) throws
    -> Bool
  {
    guard timeout.isFinite, timeout > 0, message.attachmentsCount > 0,
      message.unsentAt == nil
    else { return false }
    let attachments = try store.attachments(for: message.rowID)
    guard attachments.count < message.attachmentsCount || attachments.contains(where: \.missing)
    else {
      attachmentDeadlines.removeValue(forKey: message.rowID)
      return false
    }
    let clock = ContinuousClock()
    let deadline =
      attachmentDeadlines[message.rowID] ?? clock.now.advanced(by: .seconds(min(timeout, 60)))
    if clock.now >= deadline {
      attachmentDeadlines.removeValue(forKey: message.rowID)
      return false
    }
    attachmentDeadlines[message.rowID] = deadline
    return true
  }

}
