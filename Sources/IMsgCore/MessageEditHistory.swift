import CoreFoundation
import Foundation
import SQLite

/// Stored versions of surviving parts only. Withdrawn text is never returned.
public struct MessageEditHistory: Sendable, Equatable {
  public let versionsByPart: [Int: [String]]
  public let unsentParts: [Int]

  static func decode(_ data: Data, fullyRetracted: Bool) -> Self? {
    guard
      let info = try? PropertyListSerialization.propertyList(
        from: data, options: [], format: nil) as? [String: Any]
    else { return nil }
    let rawWithdrawn = info["rp"] as? [Any] ?? []
    let withdrawn = Set(rawWithdrawn.compactMap(partIndex))
    let withdrawalMetadataValid =
      (info["rp"] == nil || info["rp"] is [Any])
      && rawWithdrawn.allSatisfy { partIndex($0) != nil }
    let allOriginalPartsWithdrawn =
      (info["otr"] as? [String: Any]).map { originals in
        !originals.isEmpty
          && originals.keys.allSatisfy { key in
            Int(key).map { $0 >= 0 && withdrawn.contains($0) } == true
          }
      } ?? false
    var parts: [Int: [String]] = [:]
    if !fullyRetracted, !allOriginalPartsWithdrawn, withdrawalMetadataValid,
      let history = info["ec"] as? [String: Any]
    {
      for (key, value) in history {
        guard let index = Int(key), index >= 0, String(index) == key,
          !withdrawn.contains(index), let versions = value as? [[String: Any]]
        else { continue }
        let ordered = versions.enumerated().compactMap {
          offset, version -> (Int, Double, String)? in
          guard let body = version["t"] as? Data else { return nil }
          let date = timestamp(version["d"])
          return (offset, date, TypedStreamParser.parseAttributedBody(body))
        }.sorted {
          $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 < $1.1
        }
        if !ordered.isEmpty { parts[index] = ordered.map { $0.2 } }
      }
    }
    guard !parts.isEmpty || !withdrawn.isEmpty else { return nil }
    return Self(versionsByPart: parts, unsentParts: withdrawn.sorted())
  }

  private static func partIndex(_ value: Any) -> Int? {
    guard let number = value as? NSNumber,
      CFGetTypeID(number) != CFBooleanGetTypeID(),
      let index = Int(exactly: number.doubleValue), index >= 0
    else { return nil }
    return index
  }

  private static func timestamp(_ value: Any?) -> Double {
    guard let number = value as? NSNumber,
      CFGetTypeID(number) != CFBooleanGetTypeID(),
      number.doubleValue.isFinite, number.doubleValue > 0
    else { return 0 }
    return number.doubleValue
  }
}

extension MessageStore {
  /// Reads edit metadata on demand, including rows whose date_edited is zero.
  public func editHistory(for messageID: Int64) throws -> MessageEditHistory? {
    guard messageID > 0, schema.hasMessageSummaryInfoColumn else { return nil }
    let retracted = schema.hasDateRetractedColumn ? "date_retracted" : "0"
    return try withConnection { db in
      for row in try db.prepare(
        "SELECT message_summary_info, \(retracted) FROM message WHERE ROWID = ?", messageID)
      {
        guard let blob = row[0] as? Blob else { return nil }
        return MessageEditHistory.decode(
          Data(blob.bytes), fullyRetracted: (row[1] as? Int64 ?? 0) > 0)
      }
      return nil
    }
  }
}
