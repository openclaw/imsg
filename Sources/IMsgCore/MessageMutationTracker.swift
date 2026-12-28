import Foundation

struct MessageMutationTracker {
  private struct Sweep {
    let databaseVersion: MessageDatabaseVersion
    let recordsBaseline: Bool
    var rowIDs: ClosedRange<Int64>
  }

  private let store: MessageStore
  private let chatID: Int64?
  private let windowSize: Int
  private let batchLimit: Int
  private var startedAt = Date()
  private var stamps: [Int64: MessageMutationStamp] = [:]
  private var checkedVersion: MessageDatabaseVersion?
  private var sweptVersion: MessageDatabaseVersion?
  private var sweep: Sweep?

  var hasOlderRowsToCheck: Bool { sweep != nil }
  var needsCheck: Bool { checkedVersion == nil }

  init(store: MessageStore, chatID: Int64?, windowSize: Int, batchLimit: Int) {
    self.store = store
    self.chatID = chatID
    self.windowSize = windowSize
    self.batchLimit = batchLimit
  }

  mutating func recordBaseline() throws {
    startedAt = Date()
    let version = try store.mutationDatabaseVersion()
    let window = try store.newestMutationWindow(chatID: chatID, rowLimit: windowSize)
    stamps = window.stamps
    sweep = window.olderRowsEnd.map {
      Sweep(databaseVersion: version, recordsBaseline: true, rowIDs: .min...$0)
    }
  }

  mutating func recordArrivals(_ arrivals: [Int64: MessageMutationStamp]) {
    stamps.merge(arrivals) { _, arrival in arrival }
  }

  mutating func checkNewestRows(through cursor: Int64, report: (Message) -> Bool) throws -> Bool {
    let version = try store.mutationDatabaseVersion()
    guard version != checkedVersion else { return true }
    let window = try store.newestMutationWindow(chatID: chatID, rowLimit: windowSize)
    if let sweep, sweep.recordsBaseline { recordEarlierEdits(in: window, within: sweep.rowIDs) }
    guard try check(window, through: cursor, report: report) else { return false }
    checkedVersion = version
    if sweep == nil, sweptVersion != version {
      sweep = window.olderRowsEnd.map {
        Sweep(databaseVersion: version, recordsBaseline: false, rowIDs: .min...$0)
      }
      if sweep == nil { sweptVersion = version }
    }
    return true
  }

  mutating func checkOlderRows(through cursor: Int64, report: (Message) -> Bool) throws {
    guard let current = sweep else { return }
    let window = try store.oldestMutationWindow(
      chatID: chatID, in: current.rowIDs, rowLimit: windowSize)
    if current.recordsBaseline { recordEarlierEdits(in: window, within: current.rowIDs) }
    guard try check(window, through: cursor, report: report) else { return }
    if window.rowIDs.upperBound < current.rowIDs.upperBound {
      sweep?.rowIDs = (window.rowIDs.upperBound + 1)...current.rowIDs.upperBound
      return
    }
    sweep = nil
    sweptVersion = current.databaseVersion
    if checkedVersion != sweptVersion { checkedVersion = nil }
  }

  private mutating func recordEarlierEdits(
    in window: MessageMutationWindow, within rowIDs: ClosedRange<Int64>
  ) {
    for (rowID, stamp) in window.stamps where rowIDs.contains(rowID) && stamps[rowID] == nil {
      let changedAt = store.appleDate(from: max(stamp.edited, stamp.retracted))
      if changedAt <= startedAt { stamps[rowID] = stamp }
    }
  }

  private mutating func check(
    _ window: MessageMutationWindow, through cursor: Int64, report: (Message) -> Bool
  ) throws -> Bool {
    let current = window.stamps
    stamps = stamps.filter { !window.rowIDs.contains($0.key) || current[$0.key] != nil }
    var processed = 0
    for rowID in current.keys.sorted() {
      guard rowID <= cursor, let stamp = current[rowID], stamp != stamps[rowID] else { continue }
      if processed >= batchLimit { return false }
      guard
        let (loadedMessage, actualStamp) = try store.mutationMessage(rowID: rowID, chatID: chatID)
      else {
        stamps[rowID] = stamp
        continue
      }
      var message = loadedMessage
      guard message.chatID > 0 else { continue }
      processed += 1
      let event = actualStamp.event(since: stamps[rowID])
      stamps[rowID] = actualStamp
      guard let event else { continue }
      message.mutationEvent = event
      guard report(message) else { return false }
    }
    return true
  }
}
