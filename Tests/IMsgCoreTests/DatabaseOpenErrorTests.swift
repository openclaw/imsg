import Foundation
import SQLite
import SQLite3
import Testing

@testable import IMsgCore

@Test
func missingDatabaseDoesNotRecommendChangingPermissions() {
  let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
  do {
    _ = try MessageStore(path: path)
    Issue.record("A missing database should fail to open")
  } catch {
    #expect(String(describing: error).contains("--db"))
    #expect(!String(describing: error).contains("Full Disk Access"))
    #expect(!FileManager.default.fileExists(atPath: path))
  }
}

@Test(arguments: [SQLITE_CANTOPEN | (1 << 8), SQLITE_READONLY | (6 << 8)])
func copiedDatabaseOpenErrorsUseSQLiteCodes(code: Int32) {
  let error = SQLite.Result.extendedError(message: "open failed", extendedCode: code)
  let description = String(describing: MessageStore.enhance(error: error, path: "/tmp/copy.db"))
  #expect(description.contains("open failed"))
  #expect(description.contains("WAL"))
  #expect(!description.contains("Full Disk Access"))
  let other = SQLite.Result.error(message: "cannot open", code: SQLITE_BUSY)
  #expect(MessageStore.enhance(error: other, path: "/tmp/copy.db") is SQLite.Result)
}
