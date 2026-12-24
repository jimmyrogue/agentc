#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

/// Socket constants that the platforms declare with different types or names.
enum SocketConstants {
  /// `SOCK_STREAM`, which Glibc declares as an enumeration.
  #if canImport(Glibc)
    static let stream = Int32(SOCK_STREAM.rawValue)
  #else
    static let stream = SOCK_STREAM
  #endif

  /// `send` flags that turn a closed connection into an error instead of SIGPIPE. macOS has no
  /// such flag; there the socket option `SO_NOSIGPIPE` does it.
  #if canImport(Darwin)
    static let sendFlags: Int32 = 0
  #else
    static let sendFlags = Int32(MSG_NOSIGNAL)
  #endif

  static let waitAll = Int32(MSG_WAITALL)
}
