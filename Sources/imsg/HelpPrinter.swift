import Commander
import Foundation
import IMsgRPC

struct HelpPrinter {
  static func printRoot(version: String, rootName: String, commands: [CommandSpec]) {
    for line in renderRoot(version: version, rootName: rootName, commands: commands) {
      StdoutWriter.writeBlock(line)
    }
  }

  static func printCommand(rootName: String, spec: CommandSpec, action: String? = nil) {
    for line in renderCommand(rootName: rootName, spec: spec, action: action) {
      StdoutWriter.writeBlock(line)
    }
  }

  static func renderRoot(version: String, rootName: String, commands: [CommandSpec]) -> [String] {
    var lines: [String] = []
    lines.append("\(rootName) \(version)")
    lines.append("Send and read iMessage / SMS from the terminal")
    lines.append("")
    lines.append("Usage:")
    lines.append("  \(rootName) <command> [options]")
    lines.append("")
    lines.append("Commands:")
    for command in commands {
      lines.append("  \(command.name)\t\(command.abstract)")
    }
    lines.append("")
    lines.append("Run '\(rootName) <command> --help' for details.")
    return lines
  }

  static func renderCommand(rootName: String, spec: CommandSpec, action: String? = nil) -> [String]
  {
    var lines: [String] = []
    let path = [rootName, spec.name, action].compactMap { $0 }.joined(separator: " ")
    lines.append(path)
    lines.append(spec.abstract)
    if let discussion = spec.discussion, !discussion.isEmpty {
      lines.append("\n\(discussion)")
    }
    lines.append("")
    lines.append("Usage:")
    let arguments = spec.signature.arguments.dropFirst(action == nil ? 0 : 1)
    let usage = usageFragment(for: spec.signature, arguments: arguments)
    lines.append("  \(path) \(usage)")
    lines.append("")

    if !arguments.isEmpty {
      lines.append("Arguments:")
      for arg in arguments {
        let optionalMark = arg.isOptional ? "?" : ""
        lines.append("  \(arg.label)\(optionalMark)\t\(arg.help ?? "")")
      }
      lines.append("")
    }

    let options = spec.signature.options
    let flags = spec.signature.flags
    if !options.isEmpty || !flags.isEmpty {
      lines.append("Options:")
      for option in options {
        let names = formatNames(option.names, expectsValue: true)
        lines.append("  \(names)\t\(option.help ?? "")")
      }
      for flag in flags {
        let names = formatNames(flag.names, expectsValue: false)
        lines.append("  \(names)\t\(flag.help ?? "")")
      }
      lines.append("")
    }

    let examples = spec.usageExamples.filter {
      action == nil || $0.hasPrefix(path + " ") || $0 == path
    }
    if !examples.isEmpty {
      lines.append("Examples:")
      for example in examples {
        lines.append("  \(example)")
      }
    }
    return lines
  }

  private static func usageFragment(
    for signature: CommandSignature, arguments: ArraySlice<ArgumentDefinition>
  ) -> String {
    var parts: [String] = []
    for argument in arguments {
      let token = argument.isOptional ? "[\(argument.label)]" : "<\(argument.label)>"
      parts.append(token)
    }
    if !signature.options.isEmpty || !signature.flags.isEmpty {
      parts.append("[options]")
    }
    return parts.joined(separator: " ")
  }

  private static func formatNames(_ names: [CommanderName], expectsValue: Bool) -> String {
    let parts = names.map(\.spelling)
    let suffix = expectsValue ? " <value>" : ""
    return parts.joined(separator: ", ") + suffix
  }
}
