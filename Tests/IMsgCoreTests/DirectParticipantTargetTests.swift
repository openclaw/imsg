import Testing

@testable import IMsgCore

private func participantTarget(
  guid: String = "iMessage;-;friend@example.com",
  participants: [String] = ["friend@example.com"],
  accountID: String? = "test-account",
  service: String = "iMessage"
) -> DirectParticipantTarget? {
  DirectParticipantTarget(
    chat: ChatInfo(
      id: 1, identifier: "friend@example.com", guid: guid, name: "", service: service,
      accountID: accountID),
    participants: participants)
}

@Test
func directParticipantTargetRequiresVerifiedDirectMembership() {
  #expect(participantTarget()?.recipient == "friend@example.com")
  #expect(participantTarget()?.accountID == "test-account")
  #expect(participantTarget()?.service == .imessage)
  #expect(participantTarget(guid: "any;-;friend@example.com") != nil)
  #expect(participantTarget(guid: "iMessage;+;friend@example.com") == nil)
  #expect(participantTarget(guid: "iMessage;-;different@example.com") == nil)
  #expect(participantTarget(guid: "SMS;-;friend@example.com") == nil)
  #expect(participantTarget(participants: []) == nil)
  #expect(participantTarget(participants: ["other@example.com"]) == nil)
  #expect(participantTarget(participants: ["friend@example.com", "other@example.com"]) == nil)
  #expect(participantTarget(accountID: nil)?.accountID == "")
  #expect(participantTarget(accountID: "  ")?.accountID == "")
  #expect(participantTarget(service: "RCS") == nil)
}

@Test(arguments: [("test-account", "test-account"), (nil, ""), ("  ", "")] as [(String?, String)])
func directParticipantTargetIsBoundToOriginalChat(account: String?, expected: String) throws {
  var captured: [String] = []
  let sender = MessageSender(runner: { _, arguments in captured = arguments })
  let target = try #require(participantTarget(accountID: account))
  try sender.send(
    MessageSendOptions(
      recipient: "", text: "hello", chatGUID: target.chatGUID,
      directParticipantTarget: target))
  #expect(Array(captured[7...9]) == [expected, "friend@example.com", "imessage"])
  try sender.send(
    MessageSendOptions(
      recipient: "", text: "hello", chatGUID: "iMessage;+;group",
      directParticipantTarget: target))
  #expect(Array(captured[7...]) == ["", "", ""])
}

@Test(arguments: [false, true])
func directParticipantRecoveryReportsTheEffectiveRoute(recovered: Bool) throws {
  let target = try #require(participantTarget())
  let sender = MessageSender(routeRunner: { _, _ in recovered })
  let sent = try sender.sendResolvingRoute(
    MessageSendOptions(
      recipient: "", text: "fixture", chatGUID: target.chatGUID, directParticipantTarget: target))
  #expect(sent.usedDirectParticipantRecovery == recovered)
  #expect(sent.service == (recovered ? .imessage : .auto))
  #expect(AppleScriptSendTransport.interpret("IMSG_RESULT\tok\trecovered\t0") == .recovered)
}

@Test
func directParticipantRecoveryDoesNotCarryOverToAnotherChat() throws {
  let target = try #require(participantTarget())
  var options = MessageSendOptions(
    recipient: "", text: "fixture", chatGUID: "iMessage;+;group", directParticipantTarget: target)
  options.usedDirectParticipantRecovery = true
  let sent = try MessageSender(routeRunner: { _, _ in true }).sendResolvingRoute(options)
  #expect(!sent.usedDirectParticipantRecovery)
}
