import Foundation
import SQLite
import Testing

@testable import imsg

@Test
func databaseCheckRequiresAnExplicitAbsolutePath() throws {
  for arguments in [["database-check"], ["database-check", "--db", "relative.db"]] {
    let result = try runIMsgProcess(arguments)
    #expect(result.status == 1)
    #expect(result.output.isEmpty)
    #expect(result.error.contains("explicit absolute database path"))
  }
}

@Test
func databaseCheckReportsOnlyPathFreeSchemaReadiness() throws {
  let path = try CommandTestDatabase.makePath()
  defer { try? FileManager.default.removeItem(atPath: path) }
  try Connection(path).execute("ALTER TABLE message ADD COLUMN guid TEXT")
  let result = try runIMsgProcess(["database-check", "--db", path, "--json"])
  #expect(result.status == 0)
  #expect(result.output.trimmingCharacters(in: .whitespacesAndNewlines) == #"{"ok":true}"#)
  #expect(result.error.isEmpty)
  let missing = path + "-missing"
  let failed = try runIMsgProcess(["database-check", "--db", missing, "--json"])
  #expect(failed.status == 1)
  #expect(failed.output.isEmpty)
  #expect(!failed.error.contains(missing))
  #expect(!failed.error.contains(URL(fileURLWithPath: missing).lastPathComponent))
  #expect(!FileManager.default.fileExists(atPath: missing))
}
