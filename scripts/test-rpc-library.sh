#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CONSUMER=$(mktemp -d)
trap 'rm -rf "$CONSUMER"' EXIT
mkdir -p "$CONSUMER/Sources/Consumer"
# Keep this a separate package: @testable and package access cannot hide a broken public API.
cat > "$CONSUMER/Package.swift" <<SWIFT
// swift-tools-version: 6.1
import PackageDescription
let package = Package(
  name: "RPCConsumer",
  platforms: [.macOS(.v14)],
  dependencies: [.package(name: "imsg", path: "$ROOT")],
  targets: [.executableTarget(name: "Consumer", dependencies: [.product(name: "IMsgRPC", package: "imsg")])]
)
SWIFT
cat > "$CONSUMER/Sources/Consumer/main.swift" <<'SWIFT'
import Foundation
import IMsgRPC

@main struct Consumer {
  static func main() async throws {
    let writer = RPCWriter(writeLine: { print($0) })
    let server = IMsgRPCServer(databasePath: "/nonexistent/library-fixture.db", output: writer)
    let requests = AsyncThrowingStream<String, Error> { continuation in
      continuation.yield(#"{"jsonrpc":"2.0","id":1,"method":"fixture.unknown"}"#)
      continuation.finish()
    }
    try await server.run(lines: requests)
    do {
      try await server.run(lines: AsyncThrowingStream { $0.finish() })
      fatalError("server reuse unexpectedly succeeded")
    } catch let error as RPCError {
      precondition(error.code == -32600)
    }
    precondition(!IMsgVersion.current.isEmpty)
  }
}
SWIFT
swift run --package-path "$CONSUMER" --scratch-path "$ROOT/.build/rpc-consumer" -j 2 Consumer > "$CONSUMER/output.json"
python3 - "$CONSUMER/output.json" <<'PY'
import json, sys
with open(sys.argv[1]) as stream:
    response = json.load(stream)
assert response['id'] == 1 and response['error']['code'] == -32601
print('External IMsgRPC consumer passed')
PY
