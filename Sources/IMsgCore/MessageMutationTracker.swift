import Foundation

struct MessageMutationTracker {
  private struct Baseline {
    let snapshot: MessageStore
    var rowIDs: ClosedRange<Int64>
  }

  private struct Sweep {
    let databaseVersion: MessageDatabaseVersion
    var rowIDs: ClosedRange<Int64>
  }

  private struct NewestCheck {
    let databaseVersion: MessageDatabaseVersion
    var afterRowID: Int64
  }

  private let store: MessageStore
  private let chatID: Int64?
  private let windowSize: Int
  private let batchLimit: Int
  private var stamps = MessageMutationStamps()
  private var baseline: Baseline?
  private var newestCheck: NewestCheck?
  private var sweep: Sweep?
  private var checkedVersion: MessageDatabaseVersion?
  private var sweptVersion: MessageDatabaseVersion?

  var hasOlderRowsToCheck: Bool { baseline != nil || sweep != nil }
  var needsCheck: Bool { checkedVersion == nil }

  init(store: MessageStore, chatID: Int64?, windowSize: Int, batchLimit: Int) {
    self.store = store
    self.chatID = chatID
    self.windowSize = windowSize
    self.batchLimit = batchLimit
  }

  /// Older rows are read later from a snapshot taken now, so changes made meanwhile still differ
  /// from the baseline whatever their dates say.
  mutating func recordBaseline() throws {
    sweptVersion = try store.mutationDatabaseVersion()
    guard let snapshot = store.mutationSnapshot() else {
      stamps.recordMissing(try store.mutationStamps(chatID: chatID))
      return
    }
    let window = try snapshot.newestMutationWindow(chatID: chatID, rowLimit: windowSize)
    stamps.recordMissing(window.stamps)
    baseline = window.olderRowsEnd.map { Baseline(snapshot: snapshot, rowIDs: .min...$0) }
  }

  mutating func releaseSnapshot() {
    baseline = nil
  }

  mutating func recordArrivals(_ arrivals: [Int64: MessageMutationStamp]) {
    for (rowID, stamp) in arrivals { stamps[rowID] = stamp }
  }

  mutating func checkNewestRows(through cursor: Int64, report: (Message) -> Bool) throws -> Bool {
    let version = try store.mutationDatabaseVersion()
    guard version != checkedVersion else { return true }
    let current = newestCheck ?? NewestCheck(databaseVersion: version, afterRowID: .min)
    let window = try store.newestMutationWindow(chatID: chatID, rowLimit: windowSize)
    if let lastRowID = try check(
      window, after: current.afterRowID, through: cursor, report: report)
    {
      newestCheck = NewestCheck(databaseVersion: current.databaseVersion, afterRowID: lastRowID)
      return false
    }
    newestCheck = nil
    checkedVersion = current.databaseVersion
    if !hasOlderRowsToCheck, sweptVersion != version {
      sweep = window.olderRowsEnd.map { Sweep(databaseVersion: version, rowIDs: .min...$0) }
      if sweep == nil { sweptVersion = version }
    }
    return checkedVersion == version
  }

  mutating func checkOlderRows(through cursor: Int64, report: (Message) -> Bool) throws {
    if let baseline { return try readBaseline(baseline) }
    guard let current = sweep else { return }
    let window = try store.oldestMutationWindow(
      chatID: chatID, in: current.rowIDs, rowLimit: windowSize)
    let lastRowID = try check(window, after: .min, through: cursor, report: report)
    if let remaining = current.rowIDs.after(lastRowID ?? window.rowIDs.upperBound) {
      sweep?.rowIDs = remaining
      return
    }
    sweep = nil
    sweptVersion = current.databaseVersion
    if checkedVersion != sweptVersion { checkedVersion = nil }
  }

  private mutating func readBaseline(_ current: Baseline) throws {
    let window = try current.snapshot.oldestMutationWindow(
      chatID: chatID, in: current.rowIDs, rowLimit: windowSize)
    stamps.recordMissing(window.stamps)
    baseline = current.rowIDs.after(window.rowIDs.upperBound).map {
      Baseline(snapshot: current.snapshot, rowIDs: $0)
    }
    if baseline == nil {
      // A check already under way may have passed rows that had no baseline yet.
      newestCheck = nil
      checkedVersion = nil
    }
  }

  /// Returns the last row looked at when the poll's budget runs out before the window does.
  private mutating func check(
    _ window: MessageMutationWindow, after firstRowID: Int64, through cursor: Int64,
    report: (Message) -> Bool
  ) throws -> Int64? {
    let current = window.stamps
    stamps.removeRows(in: window.rowIDs, notIn: current)
    var lookups = 0
    var lastRowID = firstRowID
    for rowID in current.keys.sorted() where rowID > firstRowID && rowID <= cursor {
      if let baseline, baseline.rowIDs.contains(rowID) { continue }
      guard let stamp = current[rowID], stamp != stamps[rowID] else { continue }
      if lookups >= batchLimit { return lastRowID }
      lookups += 1
      lastRowID = rowID
      guard
        let (loadedMessage, actualStamp) = try store.mutationMessage(rowID: rowID, chatID: chatID)
      else {
        stamps[rowID] = stamp
        continue
      }
      var message = loadedMessage
      guard message.chatID > 0 else { continue }
      let event = actualStamp.event(since: stamps[rowID])
      stamps[rowID] = actualStamp
      guard let event else { continue }
      message.mutationEvent = event
      guard report(message) else { return rowID }
    }
    return nil
  }
}

/// Keeps row IDs in order so that checking a window costs nothing for rows outside it.
struct MessageMutationStamps {
  private var rowIDs: [Int64] = []
  private var stamps: [Int64: MessageMutationStamp] = [:]

  subscript(rowID: Int64) -> MessageMutationStamp? {
    get { stamps[rowID] }
    set {
      let known = stamps[rowID] != nil
      stamps[rowID] = newValue
      guard known != (newValue != nil) else { return }
      let index = firstIndex(atOrAfter: rowID)
      if known { rowIDs.remove(at: index) } else { rowIDs.insert(rowID, at: index) }
    }
  }

  mutating func recordMissing(_ found: [Int64: MessageMutationStamp]) {
    for rowID in found.keys.sorted() where stamps[rowID] == nil { self[rowID] = found[rowID] }
  }

  mutating func removeRows(
    in range: ClosedRange<Int64>, notIn found: [Int64: MessageMutationStamp]
  ) {
    let start = firstIndex(atOrAfter: range.lowerBound)
    var end = start
    while end < rowIDs.count, rowIDs[end] <= range.upperBound { end += 1 }
    let kept = rowIDs[start..<end].filter { found[$0] != nil }
    guard kept.count < end - start else { return }
    for rowID in rowIDs[start..<end] where found[rowID] == nil { stamps[rowID] = nil }
    rowIDs.replaceSubrange(start..<end, with: kept)
  }

  private func firstIndex(atOrAfter rowID: Int64) -> Int {
    var low = 0
    var high = rowIDs.count
    while low < high {
      let middle = (low + high) / 2
      if rowIDs[middle] < rowID { low = middle + 1 } else { high = middle }
    }
    return low
  }
}

extension ClosedRange<Int64> {
  fileprivate func after(_ rowID: Int64) -> Self? {
    rowID < upperBound ? (rowID + 1)...upperBound : nil
  }
}
