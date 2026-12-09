import Foundation
import Testing

@testable import IMsgCore

@Test
func editHistoryRejectsMalformedMetadataAndIndices() throws {
  #expect(MessageEditHistory.decode(Data("bad plist".utf8), fullyRetracted: false) == nil)
  let info: [String: Any] = [
    "ec": [
      "0": [["t": archivedAttributedBody("")]],
      "01": [["t": archivedAttributedBody("invalid index")]],
      "-1": [["t": archivedAttributedBody("invalid index")]],
      "2": [["t": "not data"]],
    ],
    "rp": [4, 4],
  ]
  let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
  let history = try #require(MessageEditHistory.decode(data, fullyRetracted: false))
  #expect(history.versionsByPart == [0: [""]])
  #expect(history.unsentParts == [4])
}

@Test
func malformedWithdrawalMetadataSuppressesHistory() throws {
  let data = try PropertyListSerialization.data(
    fromPropertyList: [
      "ec": ["0": [["t": archivedAttributedBody("possibly withdrawn")]]],
      "rp": [true, -1, 2.5, "3", 4, 4] as [Any],
    ], format: .binary, options: 0)
  let history = try #require(MessageEditHistory.decode(data, fullyRetracted: false))
  #expect(history.versionsByPart.isEmpty)
  #expect(history.unsentParts == [4])
}

@Test
func editHistorySuppressesAllVersionsForFullyRetractedMessages() throws {
  let data = try PropertyListSerialization.data(
    fromPropertyList: ["ec": ["0": [["t": archivedAttributedBody("withdrawn")]]], "rp": [0]],
    format: .binary, options: 0)
  let history = try #require(MessageEditHistory.decode(data, fullyRetracted: true))
  #expect(history.versionsByPart.isEmpty)
  #expect(history.unsentParts == [0])
}
