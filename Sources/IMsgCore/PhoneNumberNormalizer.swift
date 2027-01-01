import Foundation
import PhoneNumberKit

final class PhoneNumberNormalizer {
  private let phoneNumberUtility = PhoneNumberUtility {
    #if os(macOS)
      if let url = packagedPhoneNumberMetadataURL() {
        return try Data(contentsOf: url)
      }
    #endif
    return try PhoneNumberUtility.defaultMetadataCallback()
  }

  func normalize(_ input: String, region: String) -> String {
    do {
      let number = try phoneNumberUtility.parse(input, withRegion: region, ignoreType: true)
      return phoneNumberUtility.format(number, toType: .e164)
    } catch {
      return input
    }
  }
}
