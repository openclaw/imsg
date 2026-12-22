import Commander

struct CommandProgram {
  let root: CommandDescriptor
  private let parser: Program

  init(root: CommandDescriptor) {
    self.root = root
    self.parser = Program(descriptors: [root])
  }

  func resolve(arguments: [String]) throws -> CommandInvocation {
    let args = arguments.dropFirst().prefix { $0 != "--" }
    let command = root.subcommands.first { $0.name == args.first }
    let signature = (command ?? root).signature.flattened()
    try checkValueSlots(in: args, signature: signature)

    let invocation: CommandInvocation
    do {
      invocation = try parser.resolve(arguments: arguments)
    } catch CommanderProgramError.parsingError(.missingArgument(let label)) {
      throw ArgumentError.positional(label)
    } catch CommanderProgramError.parsingError(.unknownOption(let option)) {
      throw ArgumentError.unknownOption(option)
    }
    try validate(invocation.parsedValues, for: invocation.descriptor)
    return invocation
  }

  static func isVersion(_ token: String) -> Bool {
    token == "--version" || token == "-V"
  }

  func validateVersionRequest(_ arguments: ArraySlice<String>) throws {
    let args = arguments.drop(while: Self.isVersion)
    let command = root.subcommands.first { $0.name == args.first }
    let signature = (command ?? root).signature.flattened()
    try checkValueSlots(in: args.prefix { $0 != "--" }, signature: signature)
    let query = CommandSignature(
      arguments: signature.arguments.map {
        .make(label: $0.label, isOptional: true, parsing: $0.parsing)
      },
      options: signature.options, flags: signature.flags)
    let tail = args.dropFirst(command == nil ? 0 : 1)
    let values = try CommandParser(signature: query).parse(arguments: Array(tail))
    try validate(values, for: command ?? root)
  }

  private func validate(_ values: ParsedValues, for command: CommandDescriptor) throws {
    let signature = command.signature.flattened()
    for option in signature.options {
      for value in values.optionValues(option.label) {
        if value.isEmpty
          && allowsEmpty(command.name, action: values.argument(0), option: option.label)
        {
          continue
        }
        let separatorsOnly =
          option.label == "participants" && value.allSatisfy { $0 == "," || $0.isWhitespace }
        if separatorsOnly || value.allSatisfy(\.isWhitespace) {
          throw ArgumentError.option(option.names.map(\.spelling).joined(separator: ", "))
        }
      }
    }
    for (index, value) in values.positional.enumerated() where value.allSatisfy(\.isWhitespace) {
      let argument = signature.arguments.dropFirst(index).first ?? signature.arguments.last
      throw ArgumentError.positional(argument?.label ?? "argument")
    }
  }

  private func checkValueSlots(in args: ArraySlice<String>, signature: CommandSignature) throws {
    let globals = root.signature.valueOptionNames
    let names = signature.valueOptionNames
    let lists = Set(
      signature.options.filter { $0.parsing == .upToNextOption }.flatMap {
        $0.names.map(\.spelling)
      })
    var currentList: String?
    for index in args.indices where args[index].hasPrefix("-") {
      if args[index] == "-" || Double(args[index]) != nil {
        if let currentList { throw ArgumentError.option(currentList) }
        throw ArgumentError.positional(signature.arguments.first?.label ?? "argument")
      }
      let parts = args[index].split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      let name = String(parts[0])
      currentList = lists.contains(name) ? name : nil
      guard names.contains(name) else { continue }
      let attached = parts.count == 2
      let value = attached ? String(parts[1]) : args[(index + 1)...].first
      guard let value, attached || !value.hasPrefix("-") else { throw ArgumentError.option(name) }
      if globals.contains(name) && value.allSatisfy(\.isWhitespace) {
        throw ArgumentError.option(name)
      }
    }
  }

  private func allowsEmpty(_ command: String, action: String?, option: String) -> Bool {
    switch (command, action, option) {
    case ("chat-name", nil, "name"), ("name-photo", "set", "lastName"): true
    default: false
    }
  }
}

extension CommandSignature {
  var valueOptionNames: Set<String> {
    Set(options.flatMap { $0.names.map(\.spelling) })
  }
}

private enum ArgumentError: Error, CustomStringConvertible {
  case option(String)
  case positional(String)
  case unknownOption(String)

  var description: String {
    let dashHint =
      "Use --option=value for values starting with '-' or put positional values after --."
    switch self {
    case .option(let name):
      let hint = name == "--participants" ? " Omit it to include all participants." : ""
      return "Invalid value for option: \(name) needs a nonblank value.\(hint) \(dashHint)"
    case .positional(let label):
      return "\(label) needs a nonblank value. Put positional values starting with '-' after --."
    case .unknownOption(let name):
      return "Unknown option \(name). \(dashHint)"
    }
  }
}
