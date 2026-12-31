import Foundation

func packagedPhoneNumberMetadataURL() -> URL? {
  guard let executable = Bundle.main.executableURL else { return nil }
  let bundleURL = executable.resolvingSymlinksInPath()
    .deletingLastPathComponent()
    .appendingPathComponent("PhoneNumberKit_PhoneNumberKit.bundle")
  return Bundle(url: bundleURL)?.url(forResource: "PhoneNumberMetadata", withExtension: "json")
}
