import Foundation

package func barePollGuid(_ guid: String) -> String {
  guard let slash = guid.lastIndex(of: "/") else { return guid }
  let next = guid.index(after: slash)
  guard next < guid.endIndex else { return guid }
  return String(guid[next...])
}
