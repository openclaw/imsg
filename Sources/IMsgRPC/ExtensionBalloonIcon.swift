import Foundation

#if os(macOS)
  import ImageIO
#endif

extension ExtensionBalloonRequest {
  package static let maximumAppIconBytes = 16 * 1024
  package static let maximumAppIconDimension = 1024

  package static func loadAppIcon(path: String) throws -> Data {
    let file = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
      .resolvingSymlinksInPath()
    guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
      let handle = try? FileHandle(forReadingFrom: file)
    else { throw ValidationError.appIconFile }
    defer { try? handle.close() }
    let data = try handle.read(upToCount: maximumAppIconBytes + 1) ?? Data()
    guard !data.isEmpty, data.count <= maximumAppIconBytes else {
      throw ValidationError.appIconSize
    }
    guard isSupportedAppIcon(data) else { throw ValidationError.appIconImage }
    return data
  }

  private static func isSupportedAppIcon(_ data: Data) -> Bool {
    #if os(macOS)
      let options = [kCGImageSourceShouldCache: false] as CFDictionary
      guard let source = CGImageSourceCreateWithData(data as CFData, options),
        CGImageSourceGetCount(source) == 1,
        let type = CGImageSourceGetType(source) as String?,
        ["public.jpeg", "public.png"].contains(type),
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options)
          as? [CFString: Any],
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
        (1...maximumAppIconDimension).contains(width),
        (1...maximumAppIconDimension).contains(height)
      else { return false }
      return CGImageSourceCreateImageAtIndex(source, 0, options) != nil
    #else
      return true
    #endif
  }
}
