import IMsgCore

package func requireNamePhotoSetCapability(
  invokeBridge: (BridgeAction, [String: Any]) async throws -> [String: Any]
) async throws {
  let status = try await invokeBridge(.status, [:])
  let selectors = status["selectors"] as? [String: Any]
  guard selectors?["namePhotoSet"] as? Bool == true else {
    throw IMsgBridgeError.bridgeNotReady(
      "running bridge does not support setting Name & Photo; restart Messages with the current imsg bridge"
    )
  }
}
