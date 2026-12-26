import Foundation
import IMsgCore

package struct ExtensionBalloonRequest {
  package static let balloonIDPrefix = "com.apple.messages.MSMessageExtensionBalloonPlugin:"

  package var balloonID: String
  package var url: String
  package var appName: String
  package var summary: String
  package var caption: String?
  package var subcaption: String?
  package var sessionID: String?
  package var replaceGUID: String?
  package var appIcon: Data?

  package enum ValidationError: Error, CustomStringConvertible, Equatable {
    case balloonID, url, urlAndURLFile, sessionID, replaceNeedsSession
    case appIconFile, appIconSize, appIconImage
    case blank(String)

    package var description: String {
      switch self {
      case .balloonID:
        return "balloon id must be \(ExtensionBalloonRequest.balloonIDPrefix)<TEAMID>:<bundle id>"
          + " for a third-party extension"
      case .url: return "url must be a data: or https: URL"
      case .urlAndURLFile: return "pass --url or --url-file, not both"
      case .sessionID: return "session must be a UUID"
      case .replaceNeedsSession: return "replace needs the session the balloon was sent with"
      case .appIconFile: return "app icon must be a readable file"
      case .appIconSize:
        return "app icon must be 1...\(ExtensionBalloonRequest.maximumAppIconBytes) bytes"
      case .appIconImage:
        let side = ExtensionBalloonRequest.maximumAppIconDimension
        return "app icon must be a JPEG or PNG image of at most \(side)x\(side) pixels"
      case .blank(let name): return "\(name) must not be blank"
      }
    }
  }

  package init(
    balloonID: String, url: String, appName: String, summary: String,
    caption: String? = nil, subcaption: String? = nil, sessionID: String? = nil,
    replaceGUID: String? = nil, appIcon: Data? = nil
  ) {
    self.balloonID = balloonID
    self.url = url
    self.appName = appName
    self.summary = summary
    self.caption = caption
    self.subcaption = subcaption
    self.sessionID = sessionID
    self.replaceGUID = replaceGUID
    self.appIcon = appIcon
  }

  package static func isThirdPartyBalloonID(_ value: String) -> Bool {
    guard value.hasPrefix(balloonIDPrefix) else { return false }
    let parts = value.dropFirst(balloonIDPrefix.count).split(
      separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return false }
    return parts[0] != "0000000000" && !parts[1].lowercased().hasPrefix("com.apple.")
  }

  package static func optional(_ value: String?, name: String) throws -> String? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw ValidationError.blank(name) }
    return trimmed
  }

  package func validate() throws {
    guard Self.isThirdPartyBalloonID(balloonID) else { throw ValidationError.balloonID }
    guard let scheme = URL(string: url, encodingInvalidCharacters: false)?.scheme?.lowercased(),
      ["data", "https"].contains(scheme)
    else { throw ValidationError.url }
    if let sessionID, UUID(uuidString: sessionID) == nil { throw ValidationError.sessionID }
    if replaceGUID != nil, sessionID == nil { throw ValidationError.replaceNeedsSession }
  }

  package func bridgeParams(chatGUID: String) -> [String: Any] {
    var params: [String: Any] = [
      "chatGuid": chatGUID,
      "balloonBundleID": balloonID,
      "url": url,
      "appName": appName,
      "summary": summary,
    ]
    if let caption { params["caption"] = caption }
    if let subcaption { params["subcaption"] = subcaption }
    if let sessionID { params["sessionIdentifier"] = sessionID }
    if let replaceGUID { params["replaceMessageGuid"] = replaceGUID }
    if let appIcon { params["appIcon"] = appIcon.base64EncodedString() }
    return params
  }
}
