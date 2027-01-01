import Foundation
import IMsgCore

/// Writes each JSON-RPC message as one line of JSON. The default sink is standard output, as
/// `imsg rpc` uses; a host running the server in process passes its own and gets the same bytes.
public final class RPCWriter: RPCOutput, Sendable {
  private let sinkLock = NSLock()
  private let writeLine: @Sendable (String) -> Void
  private let flushLines: @Sendable () -> Void

  public convenience init() {
    self.init(writeLine: { StdoutWriter.emit($0) }, flush: { StdoutWriter.flush() })
  }

  /// `writeLine` receives each message without its trailing newline; `flush` runs when the
  /// server drains at the end of its input. Callbacks are serialized and must not
  /// synchronously call back into this writer.
  public init(
    writeLine: @escaping @Sendable (String) -> Void,
    flush: @escaping @Sendable () -> Void = {}
  ) {
    self.writeLine = writeLine
    self.flushLines = flush
  }

  public func sendResponse(id: Any, result: Any) {
    send(["jsonrpc": "2.0", "id": id, "result": result])
  }

  public func sendError(id: Any?, error: RPCError) {
    let payload: [String: Any] = [
      "jsonrpc": "2.0",
      "id": id ?? NSNull(),
      "error": error.asDictionary(),
    ]
    send(payload)
  }

  public func sendNotification(method: String, params: Any) {
    send(["jsonrpc": "2.0", "method": method, "params": params])
  }

  public func flush() {
    sinkLock.withLock { flushLines() }
  }

  private func send(_ object: Any) {
    do {
      let data = try JSONSerialization.data(withJSONObject: object, options: [])
      if let output = String(data: data, encoding: .utf8) {
        emit(output)
      }
    } catch {
      emit(
        "{\"jsonrpc\":\"2.0\",\"error\":{\"code\":-32603,\"message\":\"write failed\"}}"
      )
    }
  }

  private func emit(_ line: String) {
    sinkLock.withLock { writeLine(StdoutWriter.printable(line)) }
  }
}

/// A JSON-RPC error object. `asDictionary()` gives the `error` member exactly as `RPCWriter` writes it.
public struct RPCError: Error, @unchecked Sendable {
  public let code: Int
  public let message: String
  public let data: String?
  public let structuredData: [String: Any]?

  init(code: Int, message: String, data: String?) {
    self.code = code
    self.message = message
    self.data = data
    self.structuredData = nil
  }

  private init(code: Int, message: String, structuredData: [String: Any]) {
    self.code = code
    self.message = message
    self.data = nil
    self.structuredData = structuredData
  }

  static func parseError(_ message: String) -> RPCError {
    RPCError(code: -32700, message: "Parse error", data: message)
  }

  static func invalidRequest(_ message: String) -> RPCError {
    RPCError(code: -32600, message: "Invalid Request", data: message)
  }

  static func methodNotFound(_ method: String) -> RPCError {
    RPCError(code: -32601, message: "Method not found", data: method)
  }

  static func invalidParams(_ message: String) -> RPCError {
    RPCError(code: -32602, message: "Invalid params", data: message)
  }

  static func internalError(_ message: String) -> RPCError {
    RPCError(code: -32603, message: "Internal error", data: message)
  }

  static func serverBusy(_ message: String) -> RPCError {
    RPCError(code: -32000, message: "Server busy", data: message)
  }

  static func databaseUnavailable(path: String, detail: String) -> RPCError {
    RPCError(
      code: -32002,
      message: "Database unavailable",
      structuredData: ["path": path, "detail": detail, "retryable": true]
    )
  }

  static func bridgeUnavailable() -> RPCError {
    RPCError(
      code: -32003,
      message: "Bridge unavailable",
      structuredData: [
        "detail":
          "The bridge is not started. Run imsg launch explicitly before using bridge methods.",
        "retryable": true,
      ]
    )
  }

  static func bridgeEventsUnavailable(detail: String) -> RPCError {
    RPCError(
      code: -32003,
      message: "Bridge events unavailable",
      structuredData: ["detail": detail, "retryable": true]
    )
  }

  static func deliveryFailure(_ failure: DeliveryFailure) -> RPCError {
    let unknown = failure.disposition != .notStarted
    return RPCError(
      code: unknown ? -32001 : -32603,
      message: unknown ? "Delivery outcome unknown" : "Delivery failed before dispatch",
      structuredData: deliveryData(failure)
    )
  }

  static func mutationLaneBlocked(_ failure: DeliveryFailure) -> RPCError {
    var data = deliveryData(failure)
    data["detail"] =
      "This request was blocked because a prior \(failure.operation) remains in flight and its outcome is uncertain. "
      + "Submit this request again once Messages finishes the prior one. "
      + "Restart the RPC child only after independently resolving the prior one."
    return RPCError(code: -32004, message: "Mutation lane blocked", structuredData: data)
  }

  private static func deliveryData(_ failure: DeliveryFailure) -> [String: Any] {
    [
      "retry_safe": failure.retrySafe,
      "disposition": failure.disposition.rawValue,
      "transport": failure.transport.rawValue,
      "operation": failure.operation,
      "detail": failure.detail,
    ]
  }

  public func asDictionary() -> [String: Any] {
    var dict: [String: Any] = [
      "code": code,
      "message": message,
    ]
    if let structuredData {
      dict["data"] = structuredData
    } else if let data {
      dict["data"] = data
    }
    return dict
  }
}

actor SubscriptionStore {
  struct Reservation: Sendable, Equatable {
    let id: Int
    fileprivate let generation: UInt64
  }

  enum ReservationResult: Sendable, Equatable {
    case reserved(Reservation)
    case closed
    case limitReached
  }

  enum ActivationResult: Sendable, Equatable {
    case activated
    case closed
    case removed
  }

  private enum Entry {
    case pending(generation: UInt64)
    case active(generation: UInt64, task: Task<Void, Never>)
  }

  private let limit: Int
  private var nextID = 1
  private var nextGeneration: UInt64 = 1
  private var entries: [Int: Entry] = [:]
  private var accepting = true
  private var emptyWaiters: [CheckedContinuation<Void, Never>] = []
  private var closedWaiters: [CheckedContinuation<Void, Never>] = []

  init(limit: Int) {
    self.limit = limit
  }

  func reserve() -> ReservationResult {
    guard accepting else { return .closed }
    guard entries.count < limit else { return .limitReached }
    let id = nextID
    nextID += 1
    let generation = nextGeneration
    nextGeneration += 1
    let reservation = Reservation(id: id, generation: generation)
    entries[id] = .pending(generation: generation)
    return .reserved(reservation)
  }

  func activate(_ task: Task<Void, Never>, reservation: Reservation) -> ActivationResult {
    guard accepting else { return .closed }
    guard
      case .pending(let generation) = entries[reservation.id],
      generation == reservation.generation
    else {
      return .removed
    }
    entries[reservation.id] = .active(generation: generation, task: task)
    return .activated
  }

  func cancel(_ id: Int) async {
    guard let entry = entries[id] else { return }
    await cancelEntries([id: entry])
  }

  func complete(_ reservation: Reservation) {
    guard let entry = entries[reservation.id] else { return }
    let generation: UInt64
    switch entry {
    case .pending(let value), .active(let value, _):
      generation = value
    }
    if generation == reservation.generation {
      entries.removeValue(forKey: reservation.id)
      resumeEmptyWaitersIfNeeded()
    }
  }

  func cancelAll() async {
    accepting = false
    resumeClosedWaiters()
    await cancelEntries(entries)
  }

  private func cancelEntries(_ snapshot: [Int: Entry]) async {
    var tasks: [(Reservation, Task<Void, Never>)] = []
    for (id, entry) in snapshot {
      switch entry {
      case .pending(let generation):
        complete(Reservation(id: id, generation: generation))
      case .active(let generation, let task):
        task.cancel()
        tasks.append((Reservation(id: id, generation: generation), task))
      }
    }
    for (reservation, task) in tasks {
      await task.value
      complete(reservation)
    }
  }

  var count: Int {
    entries.count
  }

  var nextIDForTesting: Int {
    nextID
  }

  func waitUntilEmpty() async {
    guard !entries.isEmpty else { return }
    await withCheckedContinuation { continuation in
      emptyWaiters.append(continuation)
    }
  }

  func waitUntilClosed() async {
    guard accepting else { return }
    await withCheckedContinuation { continuation in
      closedWaiters.append(continuation)
    }
  }

  private func resumeEmptyWaitersIfNeeded() {
    guard entries.isEmpty else { return }
    let waiters = emptyWaiters
    emptyWaiters.removeAll()
    for waiter in waiters {
      waiter.resume()
    }
  }

  private func resumeClosedWaiters() {
    let waiters = closedWaiters
    closedWaiters.removeAll()
    for waiter in waiters {
      waiter.resume()
    }
  }
}

actor SubscriptionStartGate {
  private var result: Bool?
  private var waiters: [CheckedContinuation<Bool, Never>] = []

  func wait() async -> Bool {
    if let result { return result }
    return await withCheckedContinuation { continuation in
      waiters.append(continuation)
    }
  }

  func open(_ result: Bool) {
    guard self.result == nil else { return }
    self.result = result
    let currentWaiters = waiters
    waiters.removeAll()
    for waiter in currentWaiters {
      waiter.resume(returning: result)
    }
  }
}

extension RPCServer {
  func startSubscription(
    id: Any?,
    result: [String: Any],
    consume: sending @escaping (Int) async -> Void
  ) async throws {
    let reservation: SubscriptionStore.Reservation
    switch await subscriptions.reserve() {
    case .reserved(let value):
      reservation = value
    case .closed:
      throw RPCError.serverBusy("server is shutting down")
    case .limitReached:
      throw RPCError.serverBusy("subscription limit exceeded")
    }

    let gate = SubscriptionStartGate()
    let task = Task { [subscriptions] in
      if await gate.wait(), !Task.isCancelled {
        await consume(reservation.id)
      }
      await subscriptions.complete(reservation)
    }
    let activation = await subscriptions.activate(task, reservation: reservation)
    guard activation == .activated else {
      await gate.open(false)
      task.cancel()
      await task.value
      throw RPCError.serverBusy(
        activation == .closed
          ? "server is shutting down" : "subscription was cancelled before activation")
    }

    var response = result
    response["subscription"] = reservation.id
    respond(id: id, result: response)
    await gate.open(true)
  }

  func sendViaBridge(
    chatGUID: String,
    text: String,
    file: String,
    selectedMessageGuid: String? = nil,
    textFormatting: Any? = nil,
    clientMessageGuid: String? = nil
  ) async throws -> [String: Any] {
    let action: BridgeAction = file.isEmpty ? .sendMessage : .sendAttachment
    if clientMessageGuid != nil {
      guard file.isEmpty else {
        throw RPCError.invalidParams("tracked sends do not support attachments")
      }
      let status: [String: Any]
      do {
        status = try await invokeBridge(action: .status, params: [:])
      } catch {
        throw DeliveryFailure(
          disposition: .notStarted,
          transport: .bridgeV2,
          operation: action.rawValue,
          detail: "Bridge capability inspection failed before the tracked send was published."
        )
      }
      let selectors = status["selectors"] as? [String: Any]
      guard selectors?["clientMessageGuidReservation"] as? Bool == true else {
        throw DeliveryFailure(
          disposition: .notStarted,
          transport: .bridgeV2,
          operation: action.rawValue,
          detail: "running bridge does not support caller-owned message GUIDs"
        )
      }
    }
    if !file.isEmpty {
      let requiresMetadata = !text.isEmpty || selectedMessageGuid != nil || textFormatting != nil
      if requiresMetadata {
        let status: [String: Any]
        do {
          status = try await invokeBridge(action: .status, params: [:])
        } catch {
          throw DeliveryFailure(
            disposition: .notStarted,
            transport: .bridgeV2,
            operation: action.rawValue,
            detail: "Bridge capability inspection failed before the send was published."
          )
        }
        guard status["attachment_metadata"] as? Bool == true else {
          throw RPCError.internalError(
            "running bridge does not support captioned or threaded attachments; "
              + "restart Messages with the current imsg bridge"
          )
        }
      }
      let stagedFile: String
      do {
        stagedFile = try stageAttachment(file)
      } catch {
        throw DeliveryFailure(
          disposition: .notStarted,
          transport: .bridgeV2,
          operation: action.rawValue,
          detail: "The attachment could not be staged before bridge dispatch."
        )
      }
      var params: [String: Any] = [
        "chatGuid": chatGUID, "filePath": stagedFile, "isAudioMessage": false,
      ]
      if !text.isEmpty {
        params["message"] = text
      }
      if let selectedMessageGuid {
        params["selectedMessageGuid"] = selectedMessageGuid
      }
      if let textFormatting {
        params["textFormatting"] = textFormatting
      }
      return try await invokeBridge(action: .sendAttachment, params: params)
    }
    var params: [String: Any] = ["chatGuid": chatGUID, "message": text]
    if let selectedMessageGuid {
      params["selectedMessageGuid"] = selectedMessageGuid
    }
    if let textFormatting {
      params["textFormatting"] = textFormatting
    }
    if let clientMessageGuid {
      params["clientMessageGuid"] = clientMessageGuid
    }
    let result = try await invokeBridge(action: .sendMessage, params: params)
    if let clientMessageGuid {
      guard let returnedGuid = result["messageGuid"] as? String,
        returnedGuid.caseInsensitiveCompare(clientMessageGuid) == .orderedSame
      else {
        throw DeliveryFailure(
          disposition: .mayHaveCompleted,
          transport: .bridgeV2,
          operation: action.rawValue,
          detail: "Bridge dispatched the tracked send but did not echo its exact message GUID."
        )
      }
    }
    return result
  }
}

extension RPCServer {
  func bridgeChatGUID(
    resolvedTarget: ResolvedChatTarget?,
    directChatInfo: ChatInfo?
  ) -> String? {
    if let guid = resolvedTarget?.chatGUID, !guid.isEmpty { return guid }
    if let identifier = resolvedTarget?.chatIdentifier, !identifier.isEmpty { return identifier }
    if let guid = directChatInfo?.guid, !guid.isEmpty { return guid }
    if let identifier = directChatInfo?.identifier, !identifier.isEmpty { return identifier }
    return nil
  }

}
