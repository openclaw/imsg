import Commander

struct CommandProgram {
  let root: CommandDescriptor
  private let parser: Program

  init(root: CommandDescriptor) {
    self.root = root
    self.parser = Program(descriptors: [root])
  }

  func resolve(arguments: [String]) throws -> CommandInvocation {
    let command = root.subcommands.first { $0.name == arguments.dropFirst().first }
    let signature = (command ?? root).signature.flattened()
    let normalized = try normalize(arguments[...], signature: signature)

    let invocation: CommandInvocation
    do {
      invocation = try parser.resolve(arguments: normalized)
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
    let query = CommandSignature(
      arguments: signature.arguments.map {
        .make(label: $0.label, isOptional: true, parsing: $0.parsing)
      },
      options: signature.options, flags: signature.flags)
    let tail = args.dropFirst(command == nil ? 0 : 1)
    let normalized = try normalize(tail, signature: signature)
    let values = try CommandParser(signature: query).parse(arguments: normalized)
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

  private func normalize(_ args: ArraySlice<String>, signature: CommandSignature) throws -> [String]
  {
    let globals = root.signature.valueOptionNames
    let reserved = root.signature.optionSpellings.union(signature.optionSpellings)
    var remaining = args
    var result: [String] = []
    while let token = remaining.popFirst() {
      if token == "--" { return result + [token] + remaining }
      guard token.hasPrefix("-") else {
        result.append(token)
        continue
      }
      let name = String(token.prefix { $0 != "=" })
      guard
        let option = signature.options.first(where: { $0.names.contains { $0.spelling == name } })
      else {
        result.append(token)
        continue
      }
      let attached = token != name
      let value = attached ? String(token.dropFirst(name.count + 1)) : remaining.first
      guard let value, attached || !isBoundary(value, reserved: reserved) else {
        throw ArgumentError.option(name)
      }
      if globals.contains(name) && value.allSatisfy(\.isWhitespace) {
        throw ArgumentError.option(name)
      }
      if !attached && value.hasPrefix("-") {
        let longName = option.names.map(\.spelling).first { $0.hasPrefix("--") } ?? name
        result.append("\(longName)=\(value)")
        remaining.removeFirst()
      } else {
        result.append(token)
      }
    }
    return result
  }

  private func isBoundary(_ value: String, reserved: Set<String>) -> Bool {
    guard value.hasPrefix("-") else { return false }
    let name = String(value.prefix { $0 != "=" })
    return value == "--" || name == "-h" || name == "--help" || reserved.contains(name)
      || value.wholeMatch(of: /--[A-Za-z][A-Za-z0-9-]*(=.*)?/) != nil
  }

  private func allowsEmpty(_ command: String, action: String?, option: String) -> Bool {
    switch (command, action, option) {
    case ("chat-name", nil, "name"), ("name-photo", "set", "lastName"): true
    default: false
    }
  }
}

extension CommandSignature {
  fileprivate var optionSpellings: Set<String> {
    valueOptionNames.union(flags.flatMap { $0.names.map(\.spelling) })
  }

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
      "Use --option=value for literal flag names, or put positional values after --."
    switch self {
    case .option(let name):
      let hint = name == "--participants" ? " Omit it to include all participants." : ""
      return "Invalid value for option: \(name) needs a nonblank value.\(hint) \(dashHint)"
    case .positional(let label):
      return "\(label) needs a nonblank value. Use -- before a literal flag name."
    case .unknownOption(let name):
      return "Unknown option \(name). \(dashHint)"
    }
  }
}
