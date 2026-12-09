import Dispatch
import Foundation
import IMsgRPC
import Testing

private final class CapturedLines: @unchecked Sendable {
  private let lock = NSLock()
  private var lines: [String] = []
  private var flushes = 0

  func append(_ line: String) { lock.withLock { lines.append(line) } }
  func flush() { lock.withLock { flushes += 1 } }
  func snapshot() -> ([String], Int) { lock.withLock { (lines, flushes) } }
}

private final class ConcurrentSink: @unchecked Sendable {
  private let lock = NSLock()
  private var active = 0
  private var peak = 0
  private var lines = 0

  func record(_ line: String?) {
    lock.withLock {
      active += 1
      peak = max(peak, active)
    }
    Thread.sleep(forTimeInterval: 0.002)
    lock.withLock {
      if line != nil { lines += 1 }
      active -= 1
    }
  }

  func snapshot() -> (peak: Int, lines: Int) { lock.withLock { (peak, lines) } }
}

@Test func writerCallbacksAreSerialized() {
  let sink = ConcurrentSink()
  let writer = RPCWriter(writeLine: { sink.record($0) }, flush: { sink.record(nil) })
  DispatchQueue.concurrentPerform(iterations: 32) { index in
    if index.isMultiple(of: 8) {
      writer.flush()
    } else {
      writer.sendResponse(id: index, result: ["ok": true])
    }
  }
  let result = sink.snapshot()
  #expect(result.peak == 1)
  #expect(result.lines == 28)
}

@Test func publicServerDrainsAndRejectsReuse() async throws {
  let captured = CapturedLines()
  let writer = RPCWriter(writeLine: { captured.append($0) }, flush: { captured.flush() })
  let server = IMsgRPCServer(databasePath: "/nonexistent/imsg-public-fixture.db", output: writer)
  let lines = AsyncThrowingStream<String, Error> { continuation in
    continuation.yield(#"{"jsonrpc":"2.0","id":1,"method":"no.such.method"}"#)
    continuation.yield(
      #"{"jsonrpc":"2.0","id":2,"method":"messages.history","params":{"chat_id":1}}"#)
    continuation.finish()
  }
  try await server.run(lines: lines)
  let (output, flushes) = captured.snapshot()
  #expect(output.count == 2)
  #expect(flushes == 1)
  let responses = try output.map {
    try #require(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
  }
  let errors = responses.compactMap { ($0["error"] as? [String: Any])?["code"] as? Int }
  #expect(Set(errors) == [-32601, -32002])
  do {
    try await server.run(lines: AsyncThrowingStream { $0.finish() })
    Issue.record("A server instance must reject a second run")
  } catch let error as RPCError {
    #expect(error.code == -32600)
    #expect(error.data?.contains("only once") == true)
    #expect(error.asDictionary()["code"] as? Int == -32600)
  }
  #expect(!IMsgVersion.current.isEmpty)
}

@Test func publicServerRejectsConcurrentRunAndSupportsCancellation() async throws {
  let captured = CapturedLines()
  let server = IMsgRPCServer(
    databasePath: "/nonexistent/imsg-public-fixture.db",
    output: RPCWriter(writeLine: { captured.append($0) }, flush: { captured.flush() }))
  let (lines, continuation) = AsyncThrowingStream<String, Error>.makeStream()
  let first = Task { try await server.run(lines: lines) }
  continuation.yield(#"{"jsonrpc":"2.0","id":1,"method":"no.such.method"}"#)
  for _ in 0..<100 where captured.snapshot().0.isEmpty {
    try await Task.sleep(for: .milliseconds(10))
  }
  #expect(captured.snapshot().0.count == 1)
  do {
    try await server.run(lines: AsyncThrowingStream { $0.finish() })
    Issue.record("A server instance must reject a concurrent run")
  } catch let error as RPCError {
    #expect(error.code == -32600)
  }
  first.cancel()
  do {
    try await first.value
    Issue.record("Cancellation must propagate to the host")
  } catch is CancellationError {}
  #expect(captured.snapshot().1 == 1)
  continuation.finish()
}
