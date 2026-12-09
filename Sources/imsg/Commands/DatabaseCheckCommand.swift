import Commander
import Foundation
import IMsgCore
import IMsgRPC

enum DatabaseCheckCommand {
  static let spec = CommandSpec(
    name: "database-check",
    abstract: "Check an explicit database's Messages schema without reading conversations",
    discussion:
      "Checks only schema metadata. Success does not establish account ownership or sync completion.",
    signature: CommandSignatures.withRuntimeFlags(
      CommandSignature(options: [
        .make(label: "db", names: [.long("db")], help: "Explicit absolute path to the database")
      ])
    ),
    usageExamples: ["imsg database-check --db /absolute/path/to/chat.db --json"]
  ) { values, runtime in
    guard let path = values.option("db") else {
      throw DatabaseReadiness.Failure.absolutePathRequired
    }
    try DatabaseReadiness.check(path: path)
    StdoutWriter.writeLine(runtime.jsonOutput ? #"{"ok":true}"# : "Database schema is readable")
  }
}
