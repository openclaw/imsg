import IMsgCore

func editHistoryDisplayLines(_ history: MessageEditHistory) -> [String] {
  var lines: [String] = []
  for part in history.versionsByPart.keys.sorted() {
    for (version, text) in (history.versionsByPart[part] ?? []).enumerated() {
      lines.append("  part \(part), version \(version + 1): \(text)")
    }
  }
  if !history.unsentParts.isEmpty {
    lines.append("  unsent parts: " + history.unsentParts.map(String.init).joined(separator: ", "))
  }
  return lines
}
