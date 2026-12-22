import Foundation

package enum ExpressiveSendEffect {
  package static let bubbleNames: Set<String> = ["impact", "loud", "gentle", "invisibleink"]

  package static let screenNames: [String: String] = [
    "echo": "Echo",
    "spotlight": "Spotlight",
    "balloons": "HappyBirthday",
    "confetti": "Confetti",
    "love": "Heart",
    "lasers": "Lasers",
    "fireworks": "Fireworks",
    "shootingstar": "ShootingStar",
    "celebration": "Sparkles",
    "sparkles": "Sparkles",
  ]

  package static func expand(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return raw }
    if trimmed.hasPrefix("com.apple.") { return trimmed }
    let key = trimmed.lowercased()
    if bubbleNames.contains(key) {
      return "com.apple.MobileSMS.expressivesend.\(key)"
    }
    if let token = screenNames[key] {
      return "com.apple.messages.effect.CK\(token)Effect"
    }
    return trimmed
  }
}
