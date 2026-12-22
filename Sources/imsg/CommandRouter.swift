import Commander
import Foundation
import IMsgRPC

struct CommandRouter {
  let rootName = "imsg"
  let version: String
  let specs: [CommandSpec]
  let program: CommandProgram

  init() {
    self.version = CommandRouter.resolveVersion()
    self.specs = [
      ChatsCommand.spec,
      StatsCommand.spec,
      GroupCommand.spec,
      HistoryCommand.spec,
      WatchCommand.spec,
      SendCommand.spec,
      ReactCommand.spec,
      ReadCommand.spec,
      TypingCommand.spec,
      LaunchCommand.spec,
      StatusCommand.spec,
      DatabaseCheckCommand.spec,
      RpcCommand.spec,
      CompletionsCommand.spec,
      ScheduledCommand.spec,
      ChatBackgroundCommand.spec,
      // Bridge-backed (require `imsg launch` + SIP off)
      SendRichCommand.spec,
      SendMultipartCommand.spec,
      SendAttachmentCommand.spec,
      StickerCommand.spec,
      PollCommand.spec,
      BalloonCommand.spec,
      BridgeReactCommand.spec,
      EditCommand.spec,
      UnsendCommand.spec,
      DeleteMessageCommand.spec,
      NotifyAnywaysCommand.spec,
      ChatCreateCommand.spec,
      ChatNameCommand.spec,
      ChatPhotoCommand.spec,
      ChatAddMemberCommand.spec,
      ChatRemoveMemberCommand.spec,
      ChatLeaveCommand.spec,
      ChatDeleteCommand.spec,
      ChatMarkCommand.spec,
      SearchCommand.spec,
      AccountCommand.spec,
      WhoisCommand.spec,
      NicknameCommand.spec,
      NamePhotoCommand.spec,
      ICloudCommand.spec,
    ]
    let descriptor = CommandDescriptor(
      name: rootName,
      abstract: "Send and read iMessage / SMS from the terminal",
      discussion: nil,
      signature: CommandSignatures.withRuntimeFlags(
        CommandSignature(
          options: CommandSignatures.baseOptions(), flags: [CommandSignatures.versionFlag])),
      subcommands: specs.map { $0.descriptor }
    )
    self.program = CommandProgram(root: descriptor)
  }

  func run() async -> Int32 {
    return await run(argv: CommandLine.arguments)
  }

  func run(argv: [String]) async -> Int32 {
    let arguments = argv.dropFirst()
    let options = arguments.prefix { $0 != "--" }
    let helpFlag = options.contains("--help") || options.contains("-h")
    if arguments.isEmpty || helpFlag || options.first == "help" {
      return printHelp(
        for: options, literal: arguments.dropFirst(options.count + 1).first,
        explicitTopic: !helpFlag && options.first == "help")
    }
    do {
      if options.contains(where: CommandProgram.isVersion) {
        try program.validateVersionRequest(arguments)
        StdoutWriter.writeLine(version)
        return 0
      }
      let invocation = try program.resolve(arguments: [rootName] + arguments)
      if invocation.parsedValues.flag("version") {
        StdoutWriter.writeLine(version)
        return 0
      }
      guard let commandName = invocation.path.last,
        let spec = specs.first(where: { $0.name == commandName })
      else {
        writeDiagnostic("Unknown command")
        writeDiagnostic(
          HelpPrinter.renderRoot(version: version, rootName: rootName, commands: specs).joined(
            separator: "\n"))
        return 1
      }
      let runtime = RuntimeOptions(parsedValues: invocation.parsedValues)
      try await spec.run(invocation.parsedValues, runtime)
      return 0
    } catch is BridgeOutput.EmittedError {
      return 1
    } catch is CommandOutputEmittedError {
      return 1
    } catch let error as CommanderProgramError {
      writeDiagnostic(error.description)
      if case .missingSubcommand = error {
        writeDiagnostic(
          HelpPrinter.renderRoot(version: version, rootName: rootName, commands: specs).joined(
            separator: "\n"))
      }
      return 1
    } catch {
      writeDiagnostic(String(describing: error))
      return 1
    }
  }

  private func writeDiagnostic(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
  }

  private func printHelp(for options: ArraySlice<String>, literal: String?, explicitTopic: Bool)
    -> Int32
  {
    var topics = options.dropFirst(options.first == "help" ? 1 : 0)
    guard let command = nextTopic(in: &topics, signature: program.root.signature),
      let spec = specs.first(where: { $0.name == command })
    else {
      if explicitTopic && options.count > 1 {
        writeDiagnostic("Unknown help topic. Run 'imsg help' to list commands.")
        return 1
      }
      HelpPrinter.printRoot(version: version, rootName: rootName, commands: specs)
      return 0
    }
    let topic = nextTopic(in: &topics, signature: spec.signature.flattened()) ?? literal
    let action = topic.flatMap { spec.actions.contains($0) ? $0 : nil }
    if explicitTopic && topic != nil && action == nil {
      writeDiagnostic("Unknown help topic. Run 'imsg help \(command)' for details.")
      return 1
    }
    HelpPrinter.printCommand(rootName: rootName, spec: spec, action: action)
    return 0
  }

  private func nextTopic(in tokens: inout ArraySlice<String>, signature: CommandSignature)
    -> String?
  {
    let options = signature.valueOptionNames
    while let token = tokens.popFirst() {
      if !token.hasPrefix("-") { return token }
      if options.contains(token), let value = tokens.first, !value.hasPrefix("-") {
        tokens.removeFirst()
      }
    }
    return nil
  }

  private static func resolveVersion() -> String {
    if let envVersion = ProcessInfo.processInfo.environment["IMSG_VERSION"],
      !envVersion.isEmpty
    {
      return envVersion
    }
    return IMsgVersion.current
  }
}
