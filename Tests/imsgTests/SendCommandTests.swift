import Commander
import Foundation
import SQLite
import Testing

@testable import IMsgCore
@testable import IMsgRPC
@testable import imsg

@Test
func sendCommandRejectsMissingRecipient() async {
  let values = ParsedValues(
    positional: [],
    options: ["text": ["hi"]],
    flags: []
  )
  let runtime = RuntimeOptions(parsedValues: values)
  do {
    try await SendCommand.spec.run(values, runtime)
    #expect(Bool(false))
  } catch let error as ParsedValuesError {
    #expect(error.description.contains("Missing required option"))
  } catch {
    #expect(Bool(false))
  }
}

@Test
func sendCommandResolvesUniqueContactName() async throws {
  let values = ParsedValues(
    positional: [],
    options: ["to": ["Alice"], "text": ["hi"]],
    flags: []
  )
  let runtime = RuntimeOptions(parsedValues: values)
  let resolver = MockContactResolver(
    matches: [ContactMatch(name: "Alice Smith", handle: "+15551234567")]
  )
  var captured: MessageSendOptions?
  _ = try await StdoutCapture.capture {
    try await SendCommand.run(
      values: values,
      runtime: runtime,
      sendMessage: { options in
        captured = options
        return options
      },
      resolveSentMessage: resolvedSentMessageFixture,
      storeFactory: { _ in try CommandTestDatabase.makeStoreForRPC() },
      contactResolverFactory: { _ in resolver }
    )
  }
  #expect(captured?.recipient == "+15551234567")
}

@Test
func sendCommandRejectsAmbiguousContactName() async {
  let values = ParsedValues(
    positional: [],
    options: ["to": ["John"], "text": ["hi"]],
    flags: []
  )
  let runtime = RuntimeOptions(parsedValues: values)
  let resolver = MockContactResolver(
    matches: [
      ContactMatch(name: "John Smith", handle: "+15551234567"),
      ContactMatch(name: "John Doe", handle: "+15557654321"),
    ]
  )
  do {
    try await SendCommand.run(
      values: values,
      runtime: runtime,
      sendMessage: { $0 },
      resolveSentMessage: { _, _, _, _ in nil },
      contactResolverFactory: { _ in resolver }
    )
    #expect(Bool(false))
  } catch let error as IMsgError {
    #expect(error.localizedDescription.contains("Multiple contacts match"))
  } catch {
    #expect(Bool(false))
  }
}

@Test(arguments: [
  "hi", "- milk", "- milk\n- eggs", "-foo bar", "-5d", "-33.8", "-r", "--first item",
  "--heading=Milk\n- eggs",
])
func sendCommandRunsWithStubSender(text: String) async throws {
  let values = try CommandRouter().program.resolve(
    arguments: ["imsg", "send", "--to", "+15551234567", "--text", text]
  ).parsedValues
  let runtime = RuntimeOptions(parsedValues: values)
  var captured: MessageSendOptions?
  _ = try await StdoutCapture.capture {
    try await SendCommand.run(
      values: values,
      runtime: runtime,
      sendMessage: { options in
        captured = options
        return options
      },
      resolveSentMessage: resolvedSentMessageFixture,
      storeFactory: { _ in try CommandTestDatabase.makeStoreForRPC() }
    )
  }
  #expect(captured?.recipient == "+15551234567")
  #expect(captured?.text == text)
}

@Test
func sendCommandResolvesChatID() async throws {
  let path = try CommandTestDatabase.makePath()
  let values = ParsedValues(
    positional: [],
    options: ["db": [path], "chatID": ["1"], "text": ["hi"]],
    flags: []
  )
  let runtime = RuntimeOptions(parsedValues: values)
  var captured: MessageSendOptions?
  _ = try await StdoutCapture.capture {
    try await SendCommand.run(
      values: values,
      runtime: runtime,
      sendMessage: { options in
        captured = options
        return options
      },
      resolveSentMessage: resolvedSentMessageFixture
    )
  }
  #expect(captured?.chatIdentifier == "+123")
  #expect(captured?.chatGUID == "iMessage;+;chat123")
  #expect(captured?.recipient.isEmpty == true)
}

@Test
func sendCommandJsonIncludesResolvedMessageGuidForChatTarget() async throws {
  let path = try CommandTestDatabase.makePath()
  let values = ParsedValues(
    positional: [],
    options: ["db": [path], "chatID": ["1"], "text": ["thread root"]],
    flags: ["jsonOutput"]
  )
  let runtime = RuntimeOptions(parsedValues: values)

  let output = try await StdoutCapture.capture {
    try await SendCommand.run(
      values: values,
      runtime: runtime,
      sendMessage: { $0 },
      resolveSentMessage: { _, options, chatID, _ in
        Message(
          rowID: 42,
          chatID: chatID ?? 0,
          sender: "me@icloud.com",
          text: options.text,
          date: Date(),
          isFromMe: true,
          service: "iMessage",
          handleID: nil,
          attachmentsCount: 0,
          guid: "root-guid"
        )
      }
    )
  }

  let object = try commandTestJSONObject(from: output.output)
  #expect(object["status"] as? String == "sent")
  #expect((object["id"] as? NSNumber)?.int64Value == 42)
  #expect(object["guid"] as? String == "root-guid")
  #expect(object["message_id"] as? String == "root-guid")
}

@Test
func sendCommandRejectsMisroutedChatGhost() async throws {
  let path = try CommandTestDatabase.makePath()
  let values = ParsedValues(
    positional: [],
    options: ["db": [path], "chatID": ["1"], "text": ["hi"]],
    flags: ["jsonOutput"]
  )
  let runtime = RuntimeOptions(parsedValues: values)

  do {
    try await SendCommand.run(
      values: values,
      runtime: runtime,
      sendMessage: { options in
        let db = try Connection(path)
        try db.run("INSERT INTO handle(ROWID, id) VALUES (99, 'iMessage;+;chat123')")
        try db.run(
          """
          INSERT INTO message(ROWID, handle_id, text, date, is_from_me, service)
          VALUES (99, 99, '', ?, 1, 'SMS')
          """,
          CommandTestDatabase.appleEpoch(Date())
        )
        return options
      },
      resolveSentMessage: { _, _, _, _ in nil }
    )
    #expect(Bool(false))
  } catch let failure as DeliveryFailure {
    #expect(failure.disposition == .mayHaveCompleted)
    #expect(failure.transport == .appleScript)
    #expect(failure.operation == "send")
    #expect(!failure.retrySafe)
    #expect(failure.detail.contains("unjoined empty outgoing row (99)"))
    #expect(failure.description.contains("retry is not safe"))
  }
}

@Test
func sendCommandAutoResolvesToSMSWhenDetected() async throws {
  let values = ParsedValues(
    positional: [],
    options: ["to": ["+15551234567"], "text": ["hi"], "service": ["auto"]],
    flags: []
  )
  let runtime = RuntimeOptions(parsedValues: values)
  var captured: MessageSendOptions?
  _ = try await StdoutCapture.capture {
    try await SendCommand.run(
      values: values,
      runtime: runtime,
      sendMessage: { options in
        captured = options
        return options
      },
      resolveSentMessage: resolvedSentMessageFixture,
      storeFactory: { _ in try CommandTestDatabase.makeStoreForRPC() },
      resolveService: { _, _, _ in .sms }
    )
  }
  #expect(captured?.service == .sms)
}

@Test
func sendCommandAutoResolvesUnknownToIMessage() async throws {
  let values = ParsedValues(
    positional: [],
    options: ["to": ["+15559998888"], "text": ["hi"], "service": ["auto"]],
    flags: []
  )
  let runtime = RuntimeOptions(parsedValues: values)
  var captured: MessageSendOptions?
  _ = try await StdoutCapture.capture {
    try await SendCommand.run(
      values: values,
      runtime: runtime,
      sendMessage: { options in
        captured = options
        return options
      },
      resolveSentMessage: resolvedSentMessageFixture,
      storeFactory: { _ in try CommandTestDatabase.makeStoreForRPC() },
      resolveService: { _, _, _ in .unknown }
    )
  }
  #expect(captured?.service == .auto)
  #expect(captured?.allowSMSFallback == true)
}

@Test
func sendCommandHonorsNoSMSFallbackFlag() async throws {
  let values = ParsedValues(
    positional: [],
    options: ["to": ["+15551234567"], "text": ["hi"]],
    flags: ["noSMSFallback"]
  )
  let runtime = RuntimeOptions(parsedValues: values)
  var captured: MessageSendOptions?
  _ = try await StdoutCapture.capture {
    try await SendCommand.run(
      values: values,
      runtime: runtime,
      sendMessage: { options in
        captured = options
        return options
      },
      resolveSentMessage: resolvedSentMessageFixture,
      storeFactory: { _ in try CommandTestDatabase.makeStoreForRPC() },
      resolveService: { _, _, _ in .imessage }
    )
  }
  #expect(captured?.allowSMSFallback == false)
}

@Test
func sendCommandDisablesSMSFallbackForAttachments() async throws {
  let values = ParsedValues(
    positional: [],
    options: ["to": ["+15551234567"], "text": ["hi"], "file": ["/tmp/photo.jpg"]],
    flags: []
  )
  let runtime = RuntimeOptions(parsedValues: values)
  var captured: MessageSendOptions?
  _ = try await StdoutCapture.capture {
    try await SendCommand.run(
      values: values,
      runtime: runtime,
      sendMessage: { options in
        captured = options
        return options
      },
      resolveSentMessage: resolvedSentMessageFixture,
      storeFactory: { _ in try CommandTestDatabase.makeStoreForRPC() },
      resolveService: { _, _, _ in .imessage }
    )
  }
  #expect(captured?.service == .auto)
  #expect(captured?.allowSMSFallback == false)
}

@Test
func sendCommandExplicitServiceSkipsDetection() async throws {
  let values = ParsedValues(
    positional: [],
    options: ["to": ["+15551234567"], "text": ["hi"], "service": ["imessage"]],
    flags: []
  )
  let runtime = RuntimeOptions(parsedValues: values)
  var resolverCalled = false
  var captured: MessageSendOptions?
  _ = try await StdoutCapture.capture {
    try await SendCommand.run(
      values: values,
      runtime: runtime,
      sendMessage: { options in
        captured = options
        return options
      },
      resolveSentMessage: resolvedSentMessageFixture,
      storeFactory: { _ in try CommandTestDatabase.makeStoreForRPC() },
      resolveService: { _, _, _ in
        resolverCalled = true
        return .sms
      }
    )
  }
  #expect(captured?.service == .imessage)
  #expect(captured?.allowSMSFallback == false)
  #expect(resolverCalled == false)
}
