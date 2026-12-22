import Commander
import Foundation
import SQLite
import Testing

@testable import IMsgCore
@testable import imsg

@Test(arguments: [
  ["--participants", ""], ["--participants="], ["--participants", ", ,"],
  ["--participants", "--json"], ["--participants"], ["--participants", "+123", "--participants"],
])
func invalidParticipantsNeverExposeHistory(arguments: [String]) throws {
  let file = URL(fileURLWithPath: try CommandTestDatabase.makePath())
  defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
  try Connection(file.path).execute(
    """
    INSERT INTO handle VALUES (2, 'other@example.invalid');
    INSERT INTO chat_handle_join VALUES (1, 2);
    INSERT INTO message VALUES (2, 2, 'other', 1, 0, 'iMessage');
    INSERT INTO chat_message_join VALUES (1, 2);
    """)
  let before = try Data(contentsOf: file)
  let history = ["history", "--no-contacts", "--db", file.path, "--chat-id", "1"]
  let all = try runIMsgProcess(history + ["--json"])
  #expect(all.output.split(separator: "\n").count == 2)
  let filtered = try runIMsgProcess(history + ["--participants", "+123", "--json"])
  #expect(filtered.output.split(separator: "\n").count == 1)
  #expect(!filtered.output.contains(#""sender":"other@example.invalid""#))

  let result = try runIMsgProcess(history + arguments)
  #expect(result.status == 1)
  #expect(result.output.utf8.count == 0)
  #expect(result.error.contains("--participants"))
  #expect(try Data(contentsOf: file) == before)
}

@Test(arguments: [
  ["--to", "fixture@example.invalid", "--duration", ""],
  ["--chat-guid", "  "], ["--chat-identifier", "  "], ["--to", "  "],
])
func invalidTypingNeverStartsSession(arguments: [String]) async {
  var calls: [String] = []
  _ = await StdoutCapture.capture {
    do {
      let values = try CommandRouter().program.resolve(arguments: ["imsg", "typing"] + arguments)
        .parsedValues
      try await TypingCommand.run(
        values: values, runtime: RuntimeOptions(parsedValues: values),
        storeFactory: { _ in
          calls.append("store")
          throw CocoaError(.fileReadUnknown)
        },
        startTyping: { _ in calls.append("start") },
        stopTyping: { _ in calls.append("stop") },
        typeForDuration: { _, _ in calls.append("timed") })
      Issue.record("Expected parsing to reject invalid typing arguments")
    } catch {
      #expect(String(describing: error).contains(arguments[arguments.count - 2]))
    }
  }
  #expect(calls.isEmpty)
}

@Test
func registeredOptionsRequireValuesAndHonorHelp() async throws {
  let router = CommandRouter()
  let globals = router.program.root.signature
  let globalNames = (globals.options.map(\.names) + globals.flags.map(\.names))
    .flatMap(CompletionGenerator.names)
  for spec in router.specs {
    let signature = spec.descriptor.signature.flattened()
    let command = ["imsg", spec.name]
    let targets = signature.arguments.map { argument in
      if spec.name == "name-photo" { return "set" }
      if argument.label == "shell" { return "fish" }
      return argument.help?.split(separator: "|").first.map(String.init) ?? "fixture"
    }
    let prefix = command + targets
    let names = (signature.options.map(\.names) + signature.flags.map(\.names))
      .flatMap(CompletionGenerator.names)
    let reserved = Set(names + globalNames + ["--help", "-h"])
    for (index, argument) in signature.arguments.enumerated() {
      for tail in [[], [""], [" \t"], ["--", " "]] {
        expectUsageError(router, command + targets.prefix(index) + tail, naming: argument.label)
      }
      for value in ["-", "-1.5", "-1001234567"] {
        let parsed = try router.program.resolve(
          arguments: command + targets.prefix(index) + [value])
        #expect(parsed.parsedValues.argument(index) == value)
      }
    }
    for option in signature.options {
      let clearsField =
        (spec.name == "chat-name" && option.label == "name")
        || (spec.name == "name-photo" && option.label == "lastName")
      for name in CompletionGenerator.names(option.names) {
        for value in ["-1.5", "-1001234567", "- first item"] {
          let parsed = try router.program.resolve(arguments: prefix + [name, value])
          #expect(parsed.parsedValues.option(option.label) == value)
        }
        for other in reserved {
          expectUsageError(router, prefix + [name, other], naming: name)
          expectUsageError(router, prefix + [name, other + "=value"], naming: name)
        }
        var invalid = [
          [name], [name, " \n"], [name, "--"],
          [name, "--unknown-flag"], [name, "--jsn=value"],
        ]
        if name.hasPrefix("--") {
          invalid.append([name + "= \t"])
          let literal = try router.program.resolve(arguments: prefix + [name + "=--help"])
          #expect(literal.parsedValues.option(option.label) == "--help")
        }
        for empty in [[name, ""], [name + "="]] {
          if clearsField {
            let values = try router.program.resolve(arguments: prefix + empty).parsedValues
            #expect(values.option(option.label) == "")
          } else {
            invalid.append(empty)
          }
        }
        for tail in invalid {
          expectUsageError(router, prefix + tail, naming: name)
        }
      }
    }

    let (output, _) = await StdoutCapture.capture {
      for name in names {
        for flag in ["--help", "-h"] {
          let result = await router.run(argv: prefix + [name, flag, "--invalid"])
          #expect(result == 0)
        }
      }
    }
    let headings = output.split(separator: "\n").filter { $0.hasPrefix("imsg \(spec.name)") }
    #expect(headings.count == 2 * names.count)
  }
}

private func expectUsageError(_ router: CommandRouter, _ argv: [String], naming name: String) {
  do {
    _ = try router.program.resolve(arguments: argv)
    Issue.record("Expected usage error for \(argv)")
  } catch {
    #expect(String(describing: error).contains(name), "\(argv)")
  }
}

@Test(arguments: [
  (["--version", "history", "--db", "--help"], "history"),
  (["help", "typing"], "typing"),
  (["help", "poll", "vote"], "poll vote"),
  (["poll", "--help", "--", "vote"], "poll vote"),
  (["poll", "vote", "--option-id", "-h"], "poll vote"),
  (["--help", "name-photo", "set"], "name-photo set"),
  (["scheduled", "--db", "fixture.db", "list", "--help"], "scheduled list"),
  (["completions", "zsh", "-h"], "completions"),
  (["--db", "", "history", "-h"], "history"),
  (["icloud", "sync", "--help"], "icloud sync"),
  (["chat-background", "--help", "status"], "chat-background status"),
])
func helpSelectsMostSpecificCommand(arguments: [String], command: String) throws {
  let result = try runIMsgProcess(arguments)
  #expect(result.status == 0)
  #expect(result.output.hasPrefix("imsg \(command)\n"))
  #expect(result.error.isEmpty)
}

@Test
func argumentBoundaryKeepsLiteralValuesAndRejectsEmptyRepeats() throws {
  let router = CommandRouter()
  for literal in ["--help", "-h=foo", "--unknown-flag", "-j"] {
    let send = try router.program.resolve(arguments: ["imsg", "send", "--text=" + literal])
    #expect(send.parsedValues.option("text") == literal)
  }
  expectUsageError(router, ["imsg", "send", "--text", "--to=Milk\n- eggs"], naming: "--text")
  let sticker = try router.program.resolve(arguments: ["imsg", "send-sticker", "--rotation=-15"])
  #expect(sticker.parsedValues.option("rotation") == "-15")
  let watch = ["imsg", "watch", "--participants"]
  for tail in [[",,"], ["+123", ""], ["+123", "--participants", "--json"]] {
    expectUsageError(router, watch + tail, naming: "--participants")
  }
  let valid = try router.program.resolve(arguments: watch + ["+123,+456", "-789", "--json"])
  #expect(try valid.parsedValues.messageFilter().participants == ["+123", "+456", "-789"])
  #expect(valid.parsedValues.flag("jsonOutput"))
  expectUsageError(router, ["imsg", "name-photo", "status", "--last-name="], naming: "--last-name")
  expectUsageError(router, ["imsg", "history", "--db=", "--chat-id"], naming: "--db")
  expectUsageError(router, ["imsg", "--db", "", "history"], naming: "--db")
  let unknown = try runIMsgProcess(["help", "unknown"])
  #expect(unknown.status == 1)
  #expect(unknown.output.isEmpty)
  let misplaced = try runIMsgProcess([
    "--db", "fixture.db", "history", "--participants=", "--version",
  ])
  #expect(misplaced.status == 1)
  #expect(misplaced.output.isEmpty)
  let blank = try runIMsgProcess(["--version", "--", " "])
  #expect(blank.status == 1)
  #expect(blank.output.isEmpty)
  let version = try runIMsgProcess(["--version"])
  for query in [
    ["completions", "fish", "-V"], ["--version", "completions", "fish"],
    ["completions", "--version"], ["--version", "--json"], ["--verbose", "-V"],
    ["--version", "--"], ["completions", "-1", "--version"], ["history", "--db", "- file", "-V"],
  ] {
    let result = try runIMsgProcess(query)
    #expect(result.status == 0)
    #expect(result.output == version.output)
  }
}

@Test(arguments: [["--query", "--version"], ["--query=", "-V"], ["--db", "", "--version"]])
func argumentBoundaryDoesNotMistakeMissingValuesForVersion(arguments: [String]) throws {
  let result = try runIMsgProcess(["search"] + arguments)
  #expect(result.status == 1)
  #expect(result.output.isEmpty)
  #expect(result.error.contains(arguments[0].split(separator: "=")[0]))
}

@Test
func dashLeadingParticipantStillFiltersHistory() throws {
  let file = URL(fileURLWithPath: try CommandTestDatabase.makePath())
  defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
  let result = try runIMsgProcess([
    "history", "--db", file.path, "--chat-id", "1", "--no-contacts",
    "--participants", "- other", "--json",
  ])
  #expect(result.status == 0)
  #expect(result.error.isEmpty)
  #expect(result.output.isEmpty)
}
