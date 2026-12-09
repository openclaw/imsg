import Foundation
import SQLite

extension Message {
  public enum GroupTitle: Sendable, Equatable, Codable {
    case named(String)
    case removed

    public init(from decoder: Decoder) throws {
      let container = try decoder.singleValueContainer()
      self = try container.decodeNil() ? .removed : .named(container.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
      var container = encoder.singleValueContainer()
      switch self {
      case .named(let name): try container.encode(name)
      case .removed: try container.encodeNil()
      }
    }
  }
}

extension MessageStore {
  func groupTitle(_ row: Row) throws -> Message.GroupTitle? {
    guard schema.hasGroupTitleColumn, try intValue(row, "item_type") == 2 else { return nil }
    guard let name = try row.get(Expression<String?>("group_title")) else { return .removed }
    return .named(name)
  }
}
