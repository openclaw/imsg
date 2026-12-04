import Foundation
import Testing

@testable import IMsgCore

@Test(.timeLimit(.minutes(1)))
func launcherRejectsLegacyOnlyReadiness() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let launcher = MessagesLauncher(containerPath: root.path, readyCheck: { true })
  let responder = Task.detached {
    let command = root.appendingPathComponent(".imsg-command.json")
    let response = root.appendingPathComponent(".imsg-response.json")
    while !Task.isCancelled {
      if let data = try? Data(contentsOf: command), data.count > 2 {
        try Data(#"{"success":true}"#.utf8).write(to: response, options: .atomic)
        try Data().write(to: command, options: .atomic)
      }
      try await Task.sleep(for: .milliseconds(5))
    }
  }
  defer { responder.cancel() }
  let ready = await Task.detached { launcher.isInjectedAndReady(timeout: 0.1) }.value
  #expect(!ready)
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
