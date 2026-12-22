import Commander

enum CommandSignatures {
  static let versionFlag = FlagDefinition.make(
    label: "version", names: [.long("version"), .short("V")])

  static func baseOptions() -> [OptionDefinition] {
    [
      .make(
        label: "db",
        names: [.long("db")],
        help: "Path to chat.db (defaults to ~/Library/Messages/chat.db)"
      )
    ]
  }

  static let messageFilterOptions: [OptionDefinition] = [
    .make(
      label: "participants", names: [.long("participants")],
      help: "filter by participant handles", parsing: .upToNextOption),
    .make(label: "start", names: [.long("start")], help: "ISO8601 start (inclusive)"),
    .make(label: "end", names: [.long("end")], help: "ISO8601 end (exclusive)"),
  ]

  static let attachmentFlags: [FlagDefinition] = [
    .make(
      label: "attachments", names: [.long("attachments")], help: "include attachment metadata"
    ),
    .make(
      label: "convertAttachments", names: [.long("convert-attachments")],
      help: "convert CAF/GIF attachments to model-compatible cached files"
    ),
  ]

  static func withRuntimeFlags(_ signature: CommandSignature) -> CommandSignature {
    signature.withStandardRuntimeFlags()
  }
}

extension CommanderName {
  var spelling: String {
    switch self {
    case .short(let value), .aliasShort(let value): "-\(value)"
    case .long(let value), .aliasLong(let value): "--\(value)"
    }
  }
}
