import Foundation
import IMsgCore

/// The JSON-RPC server behind `imsg rpc`, for a host that runs it in process.
///
/// It answers the same methods with the same payloads as the command, which is itself a thin
/// wrapper over this type. Requests are scheduled exactly as on standard input: reads run
/// concurrently, mutations run one at a time, and the server drains when the input ends.
public actor IMsgRPCServer {
  private let server: RPCServer
  private var started = false

  public init(
    databasePath: String = MessageStore.defaultPath,
    verbose: Bool = false,
    output: any RPCOutput = RPCWriter(),
    contactResolver: any ContactResolving = NoOpContactResolver()
  ) {
    self.server = RPCServer(
      databasePath: databasePath,
      verbose: verbose,
      output: output,
      contactResolver: contactResolver
    )
  }

  /// CLI-only entry point: its blocking stdin reader lives until process exit.
  package func runStandardInput() async throws {
    try begin()
    try await server.run()
  }

  /// Serves requests from `lines`, one JSON-RPC request per element, until the stream ends.
  public func run(lines: AsyncThrowingStream<String, Error>) async throws {
    try begin()
    try await server.run(lines: lines)
  }

  private func begin() throws {
    guard !started else {
      throw RPCError.invalidRequest("IMsgRPCServer can run only once; create a new server")
    }
    started = true
  }
}
