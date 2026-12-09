import IMsgCore

func groupRenameDisplayText(_ message: Message) -> String? {
  switch message.groupTitle {
  case .named(let name): return "[group named \"\(name)\"]"
  case .removed: return "[group name removed]"
  case nil: return nil
  }
}
