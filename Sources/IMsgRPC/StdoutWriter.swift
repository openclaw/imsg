import Dispatch
import Foundation

package enum StdoutWriter {
  private static let queue = DispatchQueue(label: "imsg.stdout.writer")

  private static let jsonEncoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    return encoder
  }()

  package static func writeLine(_ line: String) {
    emit(printable(line))
  }

  package static func writeBlock(_ text: String, prefix: String = "") {
    emit(printable(prefix) + printable(text, multiline: true))
  }

  static func printable(_ text: String, multiline: Bool = false) -> String {
    var result = ""
    var start = text.startIndex
    let scalars = text.unicodeScalars
    for index in scalars.indices {
      let value = scalars[index].value
      guard value < 32 || (127...159).contains(value) || value == 0x2028 || value == 0x2029 else {
        continue
      }
      if multiline && (value == 9 || value == 10) { continue }
      result.unicodeScalars.append(contentsOf: scalars[start..<index])
      result += String(format: "\\u%04x", value)
      start = scalars.index(after: index)
    }
    guard start != text.startIndex else { return text }
    result.unicodeScalars.append(contentsOf: scalars[start...])
    return result
  }

  static func emit(_ line: String) {
    queue.sync {
      FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }
  }

  package static func writeJSONLine<T: Encodable>(_ value: T) throws {
    let data = try jsonEncoder.encode(value)
    guard let line = String(data: data, encoding: .utf8), !line.isEmpty else { return }
    writeLine(line)
  }

  static func flush() {
    queue.sync {}
  }
}
