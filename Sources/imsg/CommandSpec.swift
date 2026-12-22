import Commander

struct CommandSpec: Sendable {
  let name: String
  let abstract: String
  let discussion: String?
  let signature: CommandSignature
  let usageExamples: [String]
  let run: @Sendable (ParsedValues, RuntimeOptions) async throws -> Void

  var actions: [String] {
    guard let argument = signature.arguments.first, argument.label == "action" else { return [] }
    return argument.help?.split(separator: "|").map(String.init) ?? []
  }

  var descriptor: CommandDescriptor {
    CommandDescriptor(
      name: name,
      abstract: abstract,
      discussion: discussion,
      signature: CommandSignature(
        flags: [CommandSignatures.versionFlag],
        optionGroups: [signature])
    )
  }
}
