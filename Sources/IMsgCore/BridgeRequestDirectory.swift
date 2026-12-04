import Foundation

enum BridgeRequestDirectory {
  static func ensure(_ path: String) throws {
    if SecurePath.hasSymlinkComponent(path) {
      throw IMsgBridgeError.ioError("\(path) traverses a symlink")
    }
    var isDir: ObjCBool = false
    if FileManager.default.fileExists(atPath: path, isDirectory: &isDir) {
      if isDir.boolValue { return }
      throw IMsgBridgeError.ioError("\(path) exists and is not a directory")
    }
    do {
      try FileManager.default.createDirectory(
        atPath: path,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      if SecurePath.hasSymlinkComponent(path) {
        throw IMsgBridgeError.ioError("\(path) traverses a symlink (post-mkdir)")
      }
    } catch let error as IMsgBridgeError {
      throw error
    } catch {
      throw IMsgBridgeError.ioError("mkdir \(path): \(error.localizedDescription)")
    }
  }
}
