import Foundation
import Testing

@testable import IMsgCore

@Test(.timeLimit(.minutes(1)))
func launcherRejectsLegacyOnlyReadiness() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let launcher = MessagesLauncher(containerPath: root.path, readyCheck: { true })
  let response = root.appendingPathComponent(".imsg-response.json")
  let observed = try await withThrowingTaskGroup(of: Void.self) { group in
    let client: Result<(accepted: Bool, emptied: Bool, ready: Bool), Error> =
      await withCheckedContinuation { completion in
        group.addTask {
          let command = root.appendingPathComponent(".imsg-command.json")
          DispatchQueue(label: "imsg.tests.legacy-readiness").async {
            completion.resume(
              returning: Result {
                let reply = try launcher.sendCommandSync(action: "ping", params: [:], timeout: 2)
                let emptied = try Data(contentsOf: response).isEmpty
                let ready = launcher.isInjectedAndReady(timeout: 0.1)
                return (reply["success"] as? Bool == true, emptied, ready)
              })
          }
          while !Task.isCancelled {
            if FileManager.default.fileExists(atPath: command.path),
              try Data(contentsOf: command).count > 2
            {
              try Data(#"{"success":true}"#.utf8).write(to: response, options: .atomic)
              try Data().write(to: command, options: .atomic)
            }
            try await Task.sleep(for: .milliseconds(5))
          }
        }
      }
    group.cancelAll()
    do {
      try await group.waitForAll()
    } catch is CancellationError {}
    return try client.get()
  }
  #expect(observed.accepted)
  #expect(observed.emptied)
  #expect(!observed.ready)
  let queued = try FileManager.default.contentsOfDirectory(atPath: launcher.bridgeInboxDirectory)
  #expect(queued.isEmpty)
}

@Test(.timeLimit(.minutes(1)))
func launcherReadinessUsesV2WithoutLaunching() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let launcher = MessagesLauncher(containerPath: root.path, readyCheck: { true })
  let responder = Task.detached {
    let inbox = URL(fileURLWithPath: launcher.bridgeInboxDirectory)
    while !Task.isCancelled {
      let files =
        (try? FileManager.default.contentsOfDirectory(
          at: inbox, includingPropertiesForKeys: nil)) ?? []
      for file in files where file.pathExtension == "json" {
        let data = try Data(contentsOf: file)
        let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(request["action"] as? String == "ping")
        let id = try #require(request["id"] as? String)
        let reply: [String: Any] = ["v": 2, "id": id, "success": true, "data": [:]]
        let output = URL(fileURLWithPath: launcher.bridgeOutboxDirectory)
          .appendingPathComponent("\(id).json")
        try JSONSerialization.data(withJSONObject: reply).write(to: output, options: .atomic)
        try FileManager.default.removeItem(at: file)
        return
      }
      try await Task.sleep(for: .milliseconds(5))
    }
  }
  defer { responder.cancel() }
  let ready = await Task.detached { launcher.isInjectedAndReady(timeout: 1) }.value
  #expect(ready)
  try await responder.value
  #expect(
    !FileManager.default.fileExists(atPath: root.appendingPathComponent(".imsg-command.json").path))
}

@Test(.timeLimit(.minutes(1)))
func launcherKeepsLegacyResponseUntilCommandIsCleared() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let launcher = MessagesLauncher(containerPath: root.path)
  let response = root.appendingPathComponent(".imsg-response.json")
  let pendingReply = Data(#"{"success":true}"#.utf8)
  try pendingReply.write(to: response)

  do {
    _ = try launcher.sendCommandSync(action: "ping", params: [:], timeout: 0.15)
    Issue.record("Expected a timeout while the command was pending")
  } catch MessagesLauncherError.commandTimeout(let action) {
    #expect(action == "ping")
  }
  let published = try Data(contentsOf: root.appendingPathComponent(".imsg-command.json"))
  let command = try #require(JSONSerialization.jsonObject(with: published) as? [String: Any])
  #expect(command["action"] as? String == "ping")
  #expect(try Data(contentsOf: response) == pendingReply)
}
