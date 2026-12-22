import Commander
import IMsgCore

enum ParsedValuesError: Error, CustomStringConvertible {
  case missingOption(String)
  case invalidOption(String)

  var description: String {
    switch self {
    case .missingOption(let name):
      return "Missing required option: --\(name)"
    case .invalidOption(let name):
      return "Invalid value for option: --\(name)"
    }
  }
}

extension ParsedValues {
  func flag(_ label: String) -> Bool {
    flags.contains(label)
  }

  func option(_ label: String) -> String? {
    options[label]?.last
  }

  func requiredOption(_ label: String, name: String? = nil) throws -> String {
    guard let value = option(label) else { throw ParsedValuesError.missingOption(name ?? label) }
    return value
  }

  func optionValues(_ label: String) -> [String] {
    options[label] ?? []
  }

  func optionInt(_ label: String, name: String? = nil, minimum: Int? = nil) throws -> Int? {
    try integerOption(label, name: name, minimum: minimum)
  }

  func optionInt64(_ label: String, name: String? = nil, minimum: Int64? = nil) throws -> Int64? {
    try integerOption(label, name: name, minimum: minimum)
  }

  func optionDouble(_ label: String, name: String? = nil) throws -> Double? {
    guard let raw = option(label) else { return nil }
    guard let value = Double(raw), value.isFinite else {
      throw ParsedValuesError.invalidOption(name ?? label)
    }
    return value
  }

  func messageFilter() throws -> MessageFilter {
    let participants = optionValues("participants")
      .flatMap { $0.split(separator: ",").map { String($0) } }
    return try MessageFilter.fromISO(
      participants: participants,
      startISO: option("start"),
      endISO: option("end")
    )
  }

  func optionChatID() throws -> Int64? {
    try optionInt64("chatID", name: "chat-id", minimum: 1)
  }

  private func integerOption<T: FixedWidthInteger>(
    _ label: String, name: String?, minimum: T?
  ) throws -> T? {
    guard let raw = option(label) else { return nil }
    guard let value = T(raw), minimum.map({ value >= $0 }) ?? true else {
      throw ParsedValuesError.invalidOption(name ?? label)
    }
    return value
  }

  func argument(_ index: Int) -> String? {
    guard positional.indices.contains(index) else { return nil }
    return positional[index]
  }
}
