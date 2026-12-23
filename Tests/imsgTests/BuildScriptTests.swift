import Foundation
import IMsgCore
import Testing

private let buildScriptRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent().deletingLastPathComponent()

private func buildFixture() throws -> URL {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent("imsg build \(UUID())")
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  return root
}

private func runBuildTool(_ executable: String, _ arguments: [String], at root: URL) throws
  -> String
{
  let process = Process()
  let pipe = Pipe()
  let reader = TestPipeReader(handle: pipe.fileHandleForReading)
  reader.startAndWaitUntilReady()
  process.executableURL = URL(fileURLWithPath: executable)
  process.arguments = arguments
  process.currentDirectoryURL = root
  process.standardOutput = pipe
  process.standardError = pipe
  try process.run()
  try pipe.fileHandleForWriting.close()
  let timedOut = ProcessTimeout.waitUntilExit(process)
  let result = reader.waitForResult()
  let output = String(decoding: result.data, as: UTF8.self)
  try #require(!timedOut && process.terminationStatus == 0, "\(executable): \(output)")
  try #require(result.errorNumber == nil)
  return output
}

@Test
func dependencyPatchesUseSelectedScratchDirectoryAndAreIdempotent() throws {
  let root = try buildFixture()
  defer { try? FileManager.default.removeItem(at: root) }
  let scratch = root.appendingPathComponent("custom scratch")
  let phone = scratch.appendingPathComponent(
    "checkouts/PhoneNumberKit/Sources/PhoneNumberKit/Bundle+Resources.swift")
  try FileManager.default.createDirectory(
    at: phone.deletingLastPathComponent(), withIntermediateDirectories: true)
  try "#if DEBUG && SWIFT_PACKAGE\nBundle.main.bundleURL,\n#endif\n".write(
    to: phone, atomically: true, encoding: .utf8)
  let script = buildScriptRoot.appendingPathComponent("scripts/patch-deps.sh").path
  _ = try runBuildTool("/bin/bash", [script, scratch.path], at: root)
  let patchedPhone = try String(contentsOf: phone, encoding: .utf8)
  #expect(!patchedPhone.contains("DEBUG &&"))
  #expect(
    patchedPhone.contains("Bundle.main.bundleURL.resolvingSymlinksInPath()"))
  _ = try runBuildTool("/bin/bash", [script, scratch.path], at: root)
  #expect(try String(contentsOf: phone, encoding: .utf8) == patchedPhone)
  #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(".build").path))
}

@Test
func releasePhoneResourceLocatorResolvesExecutableSymlinks() throws {
  let root = try buildFixture()
  defer { try? FileManager.default.removeItem(at: root) }
  let product = root.appendingPathComponent("product")
  let links = root.appendingPathComponent("links")
  let bundle = product.appendingPathComponent("PhoneNumberKit_PhoneNumberKit.bundle")
  for directory in [bundle, links] {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }
  let upstreamSource = buildScriptRoot.appendingPathComponent(
    ".build/checkouts/PhoneNumberKit/Sources/PhoneNumberKit/Bundle+Resources.swift")
  let scratch = root.appendingPathComponent("scratch")
  let source = scratch.appendingPathComponent(
    "checkouts/PhoneNumberKit/Sources/PhoneNumberKit/Bundle+Resources.swift")
  try FileManager.default.createDirectory(
    at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
  try FileManager.default.copyItem(at: upstreamSource, to: source)
  _ = try runBuildTool(
    "/bin/bash",
    [buildScriptRoot.appendingPathComponent("scripts/patch-deps.sh").path, scratch.path],
    at: root)
  let shim = root.appendingPathComponent("LegacyAccessor.swift")
  try """
  import Foundation
  extension Bundle {
    static let module: Bundle = {
      let path = Bundle.main.bundleURL.appendingPathComponent("PhoneNumberKit_PhoneNumberKit.bundle")
      guard let bundle = Bundle(url: path) else { fatalError("legacy resource lookup failed") }
      return bundle
    }()
  }
  """.write(to: shim, atomically: true, encoding: .utf8)
  let main = root.appendingPathComponent("main.swift")
  try "import Foundation\nprint(Bundle.phoneNumberKit.bundleURL.resolvingSymlinksInPath().path)\n"
    .write(to: main, atomically: true, encoding: .utf8)
  let binary = product.appendingPathComponent("resource-probe")
  _ = try runBuildTool(
    "/usr/bin/xcrun",
    ["swiftc", "-D", "SWIFT_PACKAGE", source.path, shim.path, main.path, "-o", binary.path],
    at: root)
  let link = links.appendingPathComponent("resource-probe")
  try FileManager.default.createSymbolicLink(at: link, withDestinationURL: binary)
  let output = try runBuildTool(link.path, [], at: root)
  #expect(
    output.trimmingCharacters(in: .whitespacesAndNewlines) == bundle.resolvingSymlinksInPath().path)
}

@Test
func developmentHelperGeneratesVersionAndTargetsDeclaredMacOSMinimum() throws {
  let root = try buildFixture()
  defer { try? FileManager.default.removeItem(at: root) }
  let sources = root.appendingPathComponent("Sources")
  try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
  try FileManager.default.copyItem(
    at: buildScriptRoot.appendingPathComponent("Sources/IMsgHelper"),
    to: sources.appendingPathComponent("IMsgHelper"))
  let scripts = root.appendingPathComponent("scripts")
  try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
  try FileManager.default.copyItem(
    at: buildScriptRoot.appendingPathComponent("scripts/generate-version.sh"),
    to: scripts.appendingPathComponent("generate-version.sh"))
  let version = "7.8.9-build-fixture"
  try "MARKETING_VERSION=\(version)\n".write(
    to: root.appendingPathComponent("version.env"), atomically: true, encoding: .utf8)
  _ = try runBuildTool(
    "/usr/bin/make",
    ["-f", buildScriptRoot.appendingPathComponent("Makefile").path, "build-dylib"], at: root)
  let binary = root.appendingPathComponent(".build/release/imsg-bridge-helper.dylib")
  let metadata = try runBuildTool(
    "/usr/bin/xcrun", ["vtool", "-show-build", binary.path], at: root)
  #expect(metadata.contains("minos 14.0"))
  let strings = try runBuildTool("/usr/bin/strings", [binary.path], at: root)
  #expect(strings.split(separator: "\n").contains(Substring(version)))
  let cliVersion = try String(
    contentsOf: sources.appendingPathComponent("IMsgRPC/Version.swift"), encoding: .utf8)
  #expect(cliVersion.contains(version))
}

@Test(arguments: ["debug", "release"])
func linuxArchivePreservesBuildProduct(mode: String) throws {
  let root = try buildFixture()
  defer { try? FileManager.default.removeItem(at: root) }
  let product = root.appendingPathComponent("imsg")
  try "original".write(to: product, atomically: true, encoding: .utf8)
  let script = buildScriptRoot.appendingPathComponent("scripts/build-linux.sh").path
  let tools = #"""
    uname() { echo Linux; }
    swift() {
      case "$1" in
        -print-target-info) echo '{"target":{"triple":"fixture-linux"}}' ;;
        build) if [[ "${!#}" == --show-bin-path ]]; then pwd; fi ;;
        *) return 1 ;;
      esac
    }
    strip() {
      [[ $# == 2 && $1 == --strip-debug ]] || return 1
      printf stripped > "$2"
    }
    export -f uname swift strip
    export OUTPUT_DIR="$PWD" BUILD_MODE="$1"
    exec /bin/bash "$0"
    """#
  _ = try runBuildTool("/bin/bash", ["-c", tools, script, mode], at: root)
  let archive = root.appendingPathComponent("imsg-linux-fixture.tar.gz")
  let packed = try runBuildTool("/usr/bin/tar", ["-xOzf", archive.path, "./imsg"], at: root)
  #expect(try String(contentsOf: product, encoding: .utf8) == "original")
  #expect(packed == (mode == "release" ? "stripped" : "original"))
}
