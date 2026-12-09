import Foundation
import Testing

@testable import IMsgCore
@testable import IMsgRPC

private let rpcPreparedRichLinkFixture = PreparedRichLinkPreview(
  originalURL: "https://imsg.sh",
  resolvedURL: "https://imsg.sh/",
  title: "imsg",
  image: nil
)

private func rpcRichLinkCapableStatus() -> [String: Any] {
  [
    "selectors": [
      "urlPreviewMessage": true,
      "sendRichLinkAction": true,
    ] as [String: Any]
  ]
}

@Test
func rpcStatusAdvertisesBridgeMessageMethods() {
  let methods = Set(kSupportedRPCMethods)

  for method in [
    "send.rich",
    "send.attachment",
    "send.multipart",
    "send.sticker",
    "poll.send",
    "messages.poll.send",
    "poll.vote",
    "messages.poll.vote",
    "polls.unvote",
    "tapback",
    "message.edit",
    "message.unsend",
    "message.delete",
    "message.notifyAnyways",
    "message.send_status",
  ] {
    #expect(methods.contains(method))
  }
}

@Test
func rpcNormalizesTapbackReactionAliases() throws {
  #expect(try normalizeBridgeReactionType("heart") == "love")
  #expect(try normalizeBridgeReactionType("thumbs-up") == "like")
  #expect(try normalizeBridgeReactionType("haha") == "laugh")
  #expect(try normalizeBridgeReactionType("question", remove: true) == "remove-question")
  #expect(try normalizeBridgeReactionType("remove-like") == "remove-like")
}

@Test
func customTapbackEmojiAcceptsOnlySingleNonClassicEmoji() {
  for emoji in ["🎉", "🤣", "💀", "👍🏽", "✌🏽", "☝🏾", "🇺🇸", "👨‍👩‍👧", "1️⃣", "☺️", "☺", "✌", "™", " 🎉 "] {
    #expect(customTapbackEmoji(emoji) == emoji.trimmingCharacters(in: .whitespaces))
  }
  for raw in ["👍", "❤️", "❤", "😂", "‼️", "❓", "like", "1", "#", "#️", "🎉🎉", "🎉 x", ""] {
    #expect(customTapbackEmoji(raw) == nil)
  }
}

@Test
func rpcTapbackSendsCustomEmojiThroughCapableBridge() async throws {
  let store = try CommandTestDatabase.makeStoreForRPC()
  let output = TestRPCOutput()
  var actions: [BridgeAction] = []
  var capturedParams: [String: Any] = [:]
  let server = RPCServer(
    store: store,
    verbose: false,
    output: output,
    invokeBridge: { action, params in
      actions.append(action)
      if action == .status {
        return ["selectors": ["emojiTapbackMessage": true] as [String: Any]]
      }
      capturedParams = params
      return [:]
    }
  )

  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":"emoji","method":"tapback","params":{"chat_id":1,"message_id":"p:1/parent-guid","emoji":"🎉","remove":true}}"#
  )

  #expect(actions == [.status, .sendReaction])
  #expect(capturedParams["emoji"] as? String == "🎉")
  #expect(capturedParams["remove"] as? Bool == true)
  #expect(capturedParams["reactionType"] == nil)
  #expect(capturedParams["selectedMessageGuid"] as? String == "p:1/parent-guid")
  let result = output.responses.first?["result"] as? [String: Any]
  #expect(result?["reaction"] as? String == "🎉")
}

@Test
func rpcTapbackRejectsCustomEmojiBeforeSendOnBridgeWithoutSupport() async throws {
  let store = try CommandTestDatabase.makeStoreForRPC()
  let output = TestRPCOutput()
  var actions: [BridgeAction] = []
  let server = RPCServer(
    store: store,
    verbose: false,
    output: output,
    invokeBridge: { action, _ in
      actions.append(action)
      return ["selectors": ["sendReaction": true] as [String: Any]]
    }
  )

  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":"emoji","method":"tapback","params":{"chat_id":1,"message_id":"parent-guid","reaction":"🎉"}}"#
  )

  #expect(actions == [.status])
  let error = output.errors.first?["error"] as? [String: Any]
  #expect(error?["code"] as? Int == -32603)
  #expect((error?["data"] as? String)?.contains("does not support emoji tapbacks") == true)
}

@Test
func rpcTapbackKeepsClassicEmojiAliasesWithoutProbingTheBridge() async throws {
  let store = try CommandTestDatabase.makeStoreForRPC()
  let output = TestRPCOutput()
  var actions: [BridgeAction] = []
  var reactionTypes: [String] = []
  let server = RPCServer(
    store: store,
    verbose: false,
    output: output,
    invokeBridge: { action, params in
      actions.append(action)
      if let reactionType = params["reactionType"] as? String { reactionTypes.append(reactionType) }
      return [:]
    }
  )

  for emoji in ["👍", "😂"] {
    await server.handleLineForTesting(
      #"{"jsonrpc":"2.0","id":"classic","method":"tapback","params":{"chat_id":1,"message_id":"parent-guid","emoji":"\#(emoji)"}}"#
    )
  }

  #expect(actions == [.sendReaction, .sendReaction])
  #expect(reactionTypes == ["like", "laugh"])
}

@Test
func rpcSendRichInvokesBridgeWithResolvedChat() async throws {
  let store = try CommandTestDatabase.makeStoreForRPC()
  let output = TestRPCOutput()
  var capturedAction: BridgeAction?
  var capturedParams: [String: Any] = [:]
  let server = RPCServer(
    store: store,
    verbose: false,
    output: output,
    invokeBridge: { action, params in
      capturedAction = action
      capturedParams = params
      return ["messageGuid": "rich-guid"]
    }
  )

  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":"rich","method":"send.rich","params":{"chat_id":1,"text":"boom","effect":"confetti","reply_to":"parent-guid"}}"#
  )

  #expect(capturedAction == .sendMessage)
  #expect(capturedParams["chatGuid"] as? String == "iMessage;+;chat123")
  #expect(capturedParams["message"] as? String == "boom")
  #expect(capturedParams["effectId"] as? String == "com.apple.messages.effect.CKConfettiEffect")
  #expect(capturedParams["selectedMessageGuid"] as? String == "parent-guid")
  let result = output.responses.first?["result"] as? [String: Any]
  #expect(result?["guid"] as? String == "rich-guid")
}

@Test
func rpcSendRichSuppressesQueuedBridgeGuid() async throws {
  let store = try CommandTestDatabase.makeStoreForRPC()
  let output = TestRPCOutput()
  let server = RPCServer(
    store: store,
    verbose: false,
    output: output,
    resolveSentMessage: { _, _, _, _ in nil },
    invokeBridge: { _, _ in
      ["messageGuid": "previous-guid", "queued": true]
    }
  )

  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":"rich","method":"send.rich","params":{"chat_id":1,"text":"boom"}}"#
  )

  let result = output.responses.first?["result"] as? [String: Any]
  #expect(result?["queued"] as? Bool == true)
  #expect(result?["guid"] == nil)
  #expect(result?["message_id"] == nil)
}

@Test
func rpcSendRichResolvesQueuedBridgeGuidBeforeResponding() async throws {
  let store = try CommandTestDatabase.makeStoreForRPC()
  let output = TestRPCOutput()
  let server = RPCServer(
    store: store,
    verbose: false,
    output: output,
    resolveSentMessage: { _, options, chatID, _ in
      #expect(options.text == "boom")
      #expect(chatID == 1)
      return Message(
        rowID: 42,
        chatID: 1,
        sender: "",
        text: "boom",
        date: Date(),
        isFromMe: true,
        service: "iMessage",
        handleID: nil,
        attachmentsCount: 0,
        guid: "actual-guid"
      )
    },
    invokeBridge: { _, _ in
      ["messageGuid": "previous-guid", "queued": true]
    }
  )

  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":"rich","method":"send.rich","params":{"chat_id":1,"text":"boom"}}"#
  )

  let result = output.responses.first?["result"] as? [String: Any]
  #expect(result?["queued"] as? Bool == true)
  #expect(result?["guid"] as? String == "actual-guid")
  #expect(result?["message_id"] as? String == "actual-guid")
}

@Test
func rpcSendRichWithRichLinkResolvesQueuedBridgeGuidWithURL() async throws {
  let store = try CommandTestDatabase.makeStoreForRPC()
  let output = TestRPCOutput()
  var actions: [BridgeAction] = []
  let server = RPCServer(
    store: store,
    verbose: false,
    output: output,
    resolveSentMessage: { _, options, chatID, _ in
      #expect(options.text == "https://imsg.sh")
      #expect(chatID == 1)
      return Message(
        rowID: 42,
        chatID: 1,
        sender: "",
        text: "https://imsg.sh",
        date: Date(),
        isFromMe: true,
        service: "iMessage",
        handleID: nil,
        attachmentsCount: 0,
        guid: "actual-rich-link-guid"
      )
    },
    invokeBridge: { action, _ in
      actions.append(action)
      if action == .status { return rpcRichLinkCapableStatus() }
      return ["messageGuid": "previous-guid", "queued": true]
    },
    prepareRichLink: { _ in rpcPreparedRichLinkFixture }
  )

  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":"rich","method":"send.rich","params":{"chat_id":1,"url":"https://imsg.sh"}}"#
  )

  let result = output.responses.first?["result"] as? [String: Any]
  #expect(result?["queued"] as? Bool == true)
  #expect(result?["guid"] as? String == "actual-rich-link-guid")
  #expect(result?["message_id"] as? String == "actual-rich-link-guid")
  #expect(actions == [.status, .sendRichLink])
}

@Test
func rpcSendAttachmentStagesFileBeforeBridgeSend() async throws {
  let store = try CommandTestDatabase.makeStoreForRPC()
  let output = TestRPCOutput()
  var stagedInput: String?
  var capturedParams: [String: Any] = [:]
  let server = RPCServer(
    store: store,
    verbose: false,
    output: output,
    invokeBridge: { _, params in
      capturedParams = params
      return ["messageGuid": "attachment-guid"]
    },
    stageAudioAttachment: { path in
      stagedInput = path
      return "/tmp/staged-voice.caf"
    }
  )

  let line =
    #"{"jsonrpc":"2.0","id":"attachment","method":"send.attachment","params":{"#
    + #""chat_id":1,"file":"~/Desktop/file.png","audio":true,"reply_to":"parent-guid","part_index":2}}"#
  await server.handleLineForTesting(line)

  #expect(stagedInput?.hasSuffix("/Desktop/file.png") == true)
  #expect(capturedParams["filePath"] as? String == "/tmp/staged-voice.caf")
  #expect(capturedParams["isAudioMessage"] as? Bool == true)
  #expect(capturedParams["selectedMessageGuid"] as? String == "parent-guid")
  #expect(capturedParams["partIndex"] as? Int == 2)
  let result = output.responses.first?["result"] as? [String: Any]
  #expect(result?["message_id"] as? String == "attachment-guid")
  #expect(result?["chat_guid"] as? String == "iMessage;+;chat123")
}

@Test
func rpcSendRichForwardsRichLinkURL() async throws {
  let store = try CommandTestDatabase.makeStoreForRPC()
  let output = TestRPCOutput()
  var capturedAction: BridgeAction?
  var capturedParams: [String: Any] = [:]
  let server = RPCServer(
    store: store,
    verbose: false,
    output: output,
    invokeBridge: { action, params in
      if action == .status { return rpcRichLinkCapableStatus() }
      capturedAction = action
      capturedParams = params
      return ["messageGuid": "rich-link-guid"]
    },
    prepareRichLink: { rawURL in
      #expect(rawURL == "https://imsg.sh")
      return rpcPreparedRichLinkFixture
    }
  )

  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":"rich","method":"send.rich","params":{"chat_id":1,"url":"https://imsg.sh"}}"#
  )

  #expect(capturedAction == .sendRichLink)
  #expect(capturedParams["message"] as? String == "https://imsg.sh")
  let preview = capturedParams["richLinkPreview"] as? [String: Any]
  #expect(preview?["version"] as? Int == 1)
  #expect(preview?["title"] as? String == "imsg")
  let result = output.responses.first?["result"] as? [String: Any]
  #expect(result?["message_id"] as? String == "rich-link-guid")
}

@Test
func rpcSendRichURLRejectsBridgeWithoutPreviewSupportBeforePreparation() async throws {
  let store = try CommandTestDatabase.makeStoreForRPC()
  let output = TestRPCOutput()
  var actions: [BridgeAction] = []
  var prepared = false
  let server = RPCServer(
    store: store,
    verbose: false,
    output: output,
    invokeBridge: { action, _ in
      actions.append(action)
      return ["selectors": ["urlPreviewMessage": true] as [String: Any]]
    },
    prepareRichLink: { _ in
      prepared = true
      return rpcPreparedRichLinkFixture
    }
  )

  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":"rich","method":"send.rich","params":{"chat_id":1,"url":"https://imsg.sh"}}"#
  )

  #expect(actions == [.status])
  #expect(!prepared)
  let error = output.errors.first?["error"] as? [String: Any]
  #expect(error?["code"] as? Int == -32603)
  #expect((error?["data"] as? String)?.contains("does not support rich links") == true)
}

@Test
func rpcSendRichURLPrefersIMessageChatForSharedIdentifier() async throws {
  let store = try CommandTestDatabase.makeStoreForRPCWithSharedIdentifier()
  let output = TestRPCOutput()
  var actions: [BridgeAction] = []
  var sentParams: [String: Any] = [:]
  let server = RPCServer(
    store: store,
    verbose: false,
    output: output,
    invokeBridge: { action, params in
      actions.append(action)
      if action == .status { return rpcRichLinkCapableStatus() }
      sentParams = params
      return ["messageGuid": "rich-link-guid"]
    },
    prepareRichLink: { _ in rpcPreparedRichLinkFixture }
  )

  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":"rich","method":"send.rich","params":{"chat_identifier":"+123","url":"https://imsg.sh"}}"#
  )

  #expect(actions == [.status, .sendRichLink])
  #expect(sentParams["chatGuid"] as? String == "iMessage;-;+123")
  let result = output.responses.first?["result"] as? [String: Any]
  #expect(result?["message_id"] as? String == "rich-link-guid")
}

@Test
func rpcBridgeMessageMethodsResolveDirectChatIdentifierToGUID() async throws {
  let store = try CommandTestDatabase.makeStoreForRPCDirectChat()
  let output = TestRPCOutput()
  var capturedParams: [String: Any] = [:]
  let server = RPCServer(
    store: store,
    verbose: false,
    output: output,
    invokeBridge: { _, params in
      capturedParams = params
      return [:]
    }
  )

  await server.handleLineForTesting(
    #"{"jsonrpc":"2.0","id":"direct","method":"tapback","params":{"chat_identifier":"+123","message_id":"message-guid","reaction":"love"}}"#
  )

  #expect(capturedParams["chatGuid"] as? String == "iMessage;-;+123")
}

@Test
func tapbackMapsOnlyClassicEmojiIncludingPresentationSelectors() throws {
  let classic = [
    ("❤", "love"), ("👍", "like"), ("👎", "dislike"),
    ("😂", "laugh"), ("‼", "emphasize"), ("❓", "question"),
  ]
  for (emoji, kind) in classic {
    for selector in ["", "\u{FE0E}", "\u{FE0F}"] {
      let value = emoji + selector
      #expect(try normalizeBridgeReactionType(value) == kind)
      #expect(try normalizeBridgeReactionType(value, remove: true) == "remove-" + kind)
      #expect(customTapbackEmoji(value) == nil)
    }
  }
  #expect(customTapbackEmoji("🤣") == "🤣")
  #expect(customTapbackEmoji("👍🏽") == "👍🏽")
}
