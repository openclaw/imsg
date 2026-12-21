import Foundation
import IMsgCore

#if os(macOS)
  import Darwin
#endif

func rpcBridgeEventPathUsable(_ path: String) -> Bool {
  #if os(macOS)
    var info = stat()
    return lstat(path, &info) == 0
      && (info.st_mode & S_IFMT) == S_IFREG
      && access(path, R_OK) == 0
  #else
    return false
  #endif
}

func bridgeEventPayload(_ event: IMsgEventTailer.Event) -> [String: Any] {
  var payload: [String: Any] = [
    "event": event.name,
    "data": event.decodedPayload(),
  ]
  if let timestamp = event.timestamp { payload["ts"] = timestamp }
  return payload
}

extension RPCServer {
  func handleBridgeEventsSubscribe(id: Any?, params: [String: Any]) async throws {
    let params = try RPCParameters(
      params,
      method: "bridge.events.subscribe",
      supportedKeys: ["buffer_limit"]
    )
    let bufferLimit = try params.integer("buffer_limit") ?? 256
    guard (1...4096).contains(bufferLimit) else {
      throw RPCError.invalidParams("buffer_limit must be an integer between 1 and 4096")
    }

    let bridge = try await bridgeSnapshot()
    guard bridge.supports(.eventStream) else {
      let detail =
        bridge.error ?? "The existing v2 bridge event log is not a readable regular file."
      throw RPCError.bridgeEventsUnavailable(detail: detail)
    }

    try await startSubscription(id: id, result: ["buffer_limit": bufferLimit, "resumable": false]) {
      [bridgeEventStreamProvider, bridgeEventsPath, output] subscriptionID in
      do {
        let stream = try bridgeEventStreamProvider(bridgeEventsPath, bufferLimit)
        for try await event in stream {
          try Task.checkCancellation()
          output.sendNotification(
            method: "bridge.event",
            params: [
              "subscription": subscriptionID,
              "event": bridgeEventPayload(event),
            ]
          )
        }
      } catch is CancellationError {
        return
      } catch is IMsgEventTailerOverflowError {
        output.sendNotification(
          method: "bridge.events.overflow",
          params: [
            "subscription": subscriptionID,
            "reason": "buffer_limit_exceeded",
            "resumable": false,
            "terminal": true,
          ]
        )
      } catch {
        if !Task.isCancelled {
          output.sendNotification(
            method: "bridge.events.error",
            params: [
              "subscription": subscriptionID,
              "error": bridgeEventTerminalError(error),
              "terminal": true,
            ]
          )
        }
      }
    }
  }
}

private func bridgeEventTerminalError(_ error: Error) -> [String: Any] {
  let code: String
  switch error {
  case IMsgEventTailerError.createFailed:
    code = "event_log_create_failed"
  case IMsgEventTailerError.openFailed:
    code = "event_log_open_failed"
  case IMsgEventTailerError.readFailed:
    code = "event_log_read_failed"
  case IMsgEventTailerError.unsupportedPlatform:
    code = "unsupported_platform"
  case IMsgEventTailerError.invalidBufferLimit:
    code = "invalid_buffer_limit"
  case IMsgEventTailerError.alreadyStarted:
    code = "event_stream_already_started"
  default:
    code = "event_stream_failed"
  }
  return ["code": code, "message": error.localizedDescription]
}
