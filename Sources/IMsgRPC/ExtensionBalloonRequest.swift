import Foundation
import IMsgCore

/// A balloon for a third-party iMessage app extension, checked by the CLI and
/// RPC before the bridge call. The helper repeats the safety checks in
/// `ExtensionBalloon.inc`.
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

  package enum ValidationError: Error, CustomStringConvertible, Equatable {
    case balloonID, url, urlAndURLFile, sessionID, replaceNeedsSession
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
      case .blank(let name): return "\(name) must not be blank"
      }
    }
  }

  package init(
    balloonID: String, url: String, appName: String, summary: String,
    caption: String? = nil, subcaption: String? = nil, sessionID: String? = nil,
    replaceGUID: String? = nil
  ) {
    self.balloonID = balloonID
    self.url = url
    self.appName = appName
    self.summary = summary
    self.caption = caption
    self.subcaption = subcaption
    self.sessionID = sessionID
    self.replaceGUID = replaceGUID
  }

  /// `<prefix><team>:<bundle id>`, refusing Apple's team (0000000000) and
  /// `com.apple.` bundles.
  package static func isThirdPartyBalloonID(_ value: String) -> Bool {
    guard value.hasPrefix(balloonIDPrefix) else { return false }
    let parts = value.dropFirst(balloonIDPrefix.count).split(
      separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return false }
    return parts[0] != "0000000000" && !parts[1].lowercased().hasPrefix("com.apple.")
  }

  /// Trims an optional value. A value that was given but is blank is an
  /// error, so `--replace ""` can't turn an update into a new balloon.
  package static func optional(_ value: String?, name: String) throws -> String? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw ValidationError.blank(name) }
    return trimmed
  }

  package func validate() throws {
    guard Self.isThirdPartyBalloonID(balloonID) else { throw ValidationError.balloonID }
    // Strict parsing, as in the helper: invalid characters are refused, not
    // percent-encoded.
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
    return params
  }
}
