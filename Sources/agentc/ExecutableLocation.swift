#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif
#if canImport(Darwin)
  import Darwin
#endif

enum ExecutableLocation {
  /// This program's own file, with links resolved. Unlike `argv[0]` and `Bundle.main`, it is
  /// right when `agentc` is found through `PATH` as a link into `agentc.app`.
  static let url: URL? = {
    #if canImport(Darwin)
      var size: UInt32 = 0
      _ = _NSGetExecutablePath(nil, &size)
      var buffer = [CChar](repeating: 0, count: Int(size) + 1)
      guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
      let path = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    #else
      let path = "/proc/self/exe"
    #endif
    return URL(fileURLWithPath: path).resolvingSymlinksInPath()
  }()
}
