import CoreGraphics
import Foundation
import ImageIO

enum BalloonIconFixture {
  static func image(width: Int = 60, height: Int = 60, type: String = "public.jpeg") throws -> Data
  {
    let data = NSMutableData()
    guard
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
      let image = context.makeImage(),
      let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    return data as Data
  }

  static func padded(_ data: Data, to count: Int) -> Data {
    data + Data(count: count - data.count)
  }

  static func withFile<T>(_ data: Data, _ body: (URL) async throws -> T) async throws -> T {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try data.write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    return try await body(file)
  }
}
