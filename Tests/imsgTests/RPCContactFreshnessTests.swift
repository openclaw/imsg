import Foundation
import Testing

@testable import IMsgCore
@testable import IMsgRPC

#if os(macOS)
  private final class RPCContactSource: @unchecked Sendable {
    private let lock = NSLock()
    private var authorizationValue: ContactCatalogAuthorization
    private var reads = 0
    private var recordsValue: [ContactCatalogRecord]

    var authorizationReads: Int { lock.withLock { reads } }

    init(
      authorization: ContactCatalogAuthorization,
      records: [ContactCatalogRecord]
    ) {
      self.authorizationValue = authorization
      self.recordsValue = records
    }

    var source: ContactCatalogSource {
      ContactCatalogSource(
        authorization: { [self] in
          lock.withLock {
            reads += 1
            return authorizationValue
          }
        },
        load: { [self] in lock.withLock { recordsValue } },
        observeChanges: { _ in {} }
      )
    }

    func setAuthorization(_ authorization: ContactCatalogAuthorization) {
      lock.withLock { authorizationValue = authorization }
    }
  }

  private final class RPCContactClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval = 0

    func now() -> TimeInterval { lock.withLock { value } }
    func advance() { lock.withLock { value += 11 } }
  }

  @Test
  func rpcChatsListBatchesNamesAndRechecksAuthorizationOnEveryRequest() async throws {
    let source = RPCContactSource(
      authorization: .authorized,
      records: [
        ContactCatalogRecord(name: "Alice", phones: ["+123"], emails: ["alice@example.com"])
      ]
    )
    let contacts = ContactResolver(region: "US", source: source.source, now: { 0 })
    let store = try CommandTestDatabase.makeStoreForRPCDirectChat()
    try store.withConnection { db in
      try db.execute(
        """
        INSERT INTO chat(ROWID, chat_identifier, guid, display_name, service_name)
        VALUES (2, 'unknown', 'iMessage;-;unknown', '', 'iMessage'),
               (3, 'alice@example.com', 'iMessage;+;group', '', 'iMessage');
        INSERT INTO chat_message_join(chat_id, message_id) VALUES (2, 5), (3, 5);
        INSERT INTO handle(ROWID, id) VALUES (3, 'alice@example.com');
        INSERT INTO chat_handle_join(chat_id, handle_id) VALUES (2, 3), (3, 3);
        """)
    }
    let output = TestRPCOutput()
    let server = RPCServer(store: store, verbose: false, output: output, contactResolver: contacts)
    let request = #"{"jsonrpc":"2.0","id":1,"method":"chats.list"}"#

    func names() async throws -> [String] {
      await server.handleLineForTesting(request)
      let result = try #require(output.responses.last?["result"] as? [String: Any])
      let chats = try #require(result["chats"] as? [[String: Any]])
      #expect(chats.count == 3)
      #expect(chats.first { $0["is_group"] as? Bool == true }?["contact_name"] == nil)
      return chats.compactMap { $0["contact_name"] as? String }
    }

    #expect(try await names() == ["Alice", "Alice"])
    let warmReads = source.authorizationReads
    #expect(try await names() == ["Alice", "Alice"])
    #expect(source.authorizationReads == warmReads + 1)
    source.setAuthorization(.unavailable)
    #expect(try await names().isEmpty)
    #expect(throws: IMsgError.self) {
      try ChatTargetResolver.resolveRecipientName("Alice", contacts: contacts)
    }
    source.setAuthorization(.authorized)
    #expect(try await names() == ["Alice", "Alice"])
  }

  @Test(arguments: ["messages.history", "messages.after", "messages.search"])
  func rpcMessagePagesBatchRepeatedSenderLookups(method: String) async throws {
    let source = RPCContactSource(
      authorization: .authorized,
      records: [ContactCatalogRecord(name: "Alice", phones: ["+123"], emails: [])])
    let contacts = ContactResolver(region: "US", source: source.source, now: { 0 })
    let store = try CommandTestDatabase.makeStoreForRPC()
    try store.withConnection { db in
      try db.execute(
        """
        INSERT INTO message(ROWID, handle_id, text, date, is_from_me, service)
        SELECT 6, handle_id, text, date, is_from_me, service FROM message WHERE ROWID = 5;
        INSERT INTO chat_message_join(chat_id, message_id) VALUES (1, 6);
        """)
    }
    let output = TestRPCOutput()
    let server = RPCServer(store: store, verbose: false, output: output, contactResolver: contacts)
    let params =
      switch method {
      case "messages.history": #"{"chat_id":1}"#
      case "messages.after": #"{"since_rowid":0}"#
      default: #"{"query":"hello"}"#
      }
    #expect(contacts.displayName(for: "+123") == "Alice")
    let warmReads = source.authorizationReads
    await server.handleLineForTesting(
      #"{"jsonrpc":"2.0","id":1,"method":"\#(method)","params":\#(params)}"#)
    let result = try #require(output.responses.first?["result"] as? [String: Any])
    let messages = try #require(result["messages"] as? [[String: Any]])
    #expect(messages.compactMap { $0["sender_name"] as? String } == ["Alice", "Alice"])
    #expect(source.authorizationReads == warmReads + 1)
  }

  @Test
  func rpcHistoryIncludesReactionSendersInTheSameLookup() async throws {
    let source = RPCContactSource(
      authorization: .authorized,
      records: [
        ContactCatalogRecord(name: "Alice", phones: ["+123"], emails: []),
        ContactCatalogRecord(name: "Bob", phones: [], emails: ["me@icloud.com"]),
      ])
    let contacts = ContactResolver(region: "US", source: source.source, now: { 0 })
    let output = TestRPCOutput()
    let server = RPCServer(
      store: try CommandTestDatabase.makeStoreForRPCWithReaction(),
      verbose: false, output: output, contactResolver: contacts)
    #expect(contacts.displayName(for: "+123") == "Alice")
    let warmReads = source.authorizationReads
    await server.handleLineForTesting(
      #"{"jsonrpc":"2.0","id":1,"method":"messages.history","params":{"chat_id":1}}"#)
    let result = try #require(output.responses.first?["result"] as? [String: Any])
    let message = try #require((result["messages"] as? [[String: Any]])?.first)
    let reaction = try #require((message["reactions"] as? [[String: Any]])?.first)
    #expect(message["sender_name"] as? String == "Alice")
    #expect(reaction["sender_name"] as? String == "Bob")
    #expect(source.authorizationReads == warmReads + 1)
  }

  @Test
  func rpcContactNameSendUsesRequestRegion() async throws {
    let source = RPCContactSource(
      authorization: .authorized,
      records: [
        ContactCatalogRecord(name: "Alice", phones: ["07700 900000"], emails: [])
      ]
    )
    let contacts = ContactResolver(region: "US", source: source.source)
    let store = try CommandTestDatabase.makeStoreForRPC()
    let output = TestRPCOutput()
    var sent: MessageSendOptions?
    let server = RPCServer(
      store: store,
      verbose: false,
      output: output,
      sendMessage: {
        sent = $0
        return $0
      },
      resolveSentMessage: resolvedSentMessageFixture,
      isBridgeReady: { false },
      contactResolver: contacts
    )

    await server.handleLineForTesting(
      #"{"jsonrpc":"2.0","id":"gb","method":"send","params":{"to":"Alice","text":"hello","region":"GB"}}"#
    )

    #expect(sent?.recipient == "+447700900000")
    #expect(sent?.region == "GB")
    #expect(output.errors.isEmpty)
  }

  @Test
  func rpcStatusTracksLiveContactOwnerHealth() async throws {
    let clock = RPCContactClock()
    let source = RPCContactSource(
      authorization: .unavailable,
      records: [
        ContactCatalogRecord(name: "Alice", phones: ["+15551234567"], emails: [])
      ]
    )
    let contacts = ContactResolver(
      region: "US",
      source: source.source,
      refreshInterval: 10,
      now: clock.now
    )
    let output = TestRPCOutput()
    let server = RPCServer(
      store: try CommandTestDatabase.makeStoreForRPC(),
      verbose: false,
      output: output,
      isBridgeReady: { false },
      contactResolver: contacts
    )

    await server.handleLineForTesting(
      #"{"jsonrpc":"2.0","id":"before","method":"status","params":{}}"#)
    source.setAuthorization(.authorized)
    clock.advance()
    await server.handleLineForTesting(
      #"{"jsonrpc":"2.0","id":"refresh","method":"status","params":{}}"#)
    #expect(contacts.contactsUnavailable == false)
    await server.handleLineForTesting(
      #"{"jsonrpc":"2.0","id":"after","method":"status","params":{}}"#)

    let before = rpcContactsAvailable(output, id: "before")
    let after = rpcContactsAvailable(output, id: "after")
    #expect(before == false)
    #expect(after == true)
  }

  private func rpcContactsAvailable(_ output: TestRPCOutput, id: String) -> Bool? {
    let response = output.responses.first { $0["id"] as? String == id }
    let result = response?["result"] as? [String: Any]
    let contacts = result?["contacts"] as? [String: Any]
    return contacts?["available"] as? Bool
  }
#endif
