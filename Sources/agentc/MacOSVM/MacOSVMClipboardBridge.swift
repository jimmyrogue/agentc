#if os(macOS)
  import Carbon.HIToolbox
  import Foundation
#endif

#if os(macOS) && arch(arm64) && canImport(AppKit) && canImport(Virtualization)
  import AppKit
  import Darwin
  import Observation
  import Synchronization
  import Virtualization
#endif

// MARK: - Pure ASCII -> macOS Virtual Keycode Mapper (Zero-Install HID Typing)

struct MacOSVMKeystroke: Equatable, Sendable {
  let keyCode: UInt16
  let shift: Bool
  let characters: String
  let unshifted: String
}

enum MacOSVMKeystrokeMapper {
  /// Maps printable US-ASCII (`0x20`...`0x7E`), newline, and tab into exact macOS
  /// ANSI virtual keycodes so `VZVirtualMachineView` forwards them over virtual USB HID.
  static func map(character: Character) -> MacOSVMKeystroke? {
    #if os(macOS)
      switch character {
      case "\n", "\r":
        return .init(keyCode: UInt16(kVK_Return), shift: false, characters: "\r", unshifted: "\r")
      case "\t":
        return .init(keyCode: UInt16(kVK_Tab), shift: false, characters: "\t", unshifted: "\t")
      case " ":
        return .init(keyCode: UInt16(kVK_Space), shift: false, characters: " ", unshifted: " ")

      // Lowercase letters
      case "a": return .init(keyCode: UInt16(kVK_ANSI_A), shift: false, characters: "a", unshifted: "a")
      case "b": return .init(keyCode: UInt16(kVK_ANSI_B), shift: false, characters: "b", unshifted: "b")
      case "c": return .init(keyCode: UInt16(kVK_ANSI_C), shift: false, characters: "c", unshifted: "c")
      case "d": return .init(keyCode: UInt16(kVK_ANSI_D), shift: false, characters: "d", unshifted: "d")
      case "e": return .init(keyCode: UInt16(kVK_ANSI_E), shift: false, characters: "e", unshifted: "e")
      case "f": return .init(keyCode: UInt16(kVK_ANSI_F), shift: false, characters: "f", unshifted: "f")
      case "g": return .init(keyCode: UInt16(kVK_ANSI_G), shift: false, characters: "g", unshifted: "g")
      case "h": return .init(keyCode: UInt16(kVK_ANSI_H), shift: false, characters: "h", unshifted: "h")
      case "i": return .init(keyCode: UInt16(kVK_ANSI_I), shift: false, characters: "i", unshifted: "i")
      case "j": return .init(keyCode: UInt16(kVK_ANSI_J), shift: false, characters: "j", unshifted: "j")
      case "k": return .init(keyCode: UInt16(kVK_ANSI_K), shift: false, characters: "k", unshifted: "k")
      case "l": return .init(keyCode: UInt16(kVK_ANSI_L), shift: false, characters: "l", unshifted: "l")
      case "m": return .init(keyCode: UInt16(kVK_ANSI_M), shift: false, characters: "m", unshifted: "m")
      case "n": return .init(keyCode: UInt16(kVK_ANSI_N), shift: false, characters: "n", unshifted: "n")
      case "o": return .init(keyCode: UInt16(kVK_ANSI_O), shift: false, characters: "o", unshifted: "o")
      case "p": return .init(keyCode: UInt16(kVK_ANSI_P), shift: false, characters: "p", unshifted: "p")
      case "q": return .init(keyCode: UInt16(kVK_ANSI_Q), shift: false, characters: "q", unshifted: "q")
      case "r": return .init(keyCode: UInt16(kVK_ANSI_R), shift: false, characters: "r", unshifted: "r")
      case "s": return .init(keyCode: UInt16(kVK_ANSI_S), shift: false, characters: "s", unshifted: "s")
      case "t": return .init(keyCode: UInt16(kVK_ANSI_T), shift: false, characters: "t", unshifted: "t")
      case "u": return .init(keyCode: UInt16(kVK_ANSI_U), shift: false, characters: "u", unshifted: "u")
      case "v": return .init(keyCode: UInt16(kVK_ANSI_V), shift: false, characters: "v", unshifted: "v")
      case "w": return .init(keyCode: UInt16(kVK_ANSI_W), shift: false, characters: "w", unshifted: "w")
      case "x": return .init(keyCode: UInt16(kVK_ANSI_X), shift: false, characters: "x", unshifted: "x")
      case "y": return .init(keyCode: UInt16(kVK_ANSI_Y), shift: false, characters: "y", unshifted: "y")
      case "z": return .init(keyCode: UInt16(kVK_ANSI_Z), shift: false, characters: "z", unshifted: "z")

      // Uppercase letters
      case "A"..."Z":
        let lower = Character(String(character).lowercased())
        guard let base = map(character: lower) else { return nil }
        return .init(
          keyCode: base.keyCode, shift: true, characters: String(character), unshifted: base.unshifted)

      // Digits & shifted number row
      case "0": return .init(keyCode: UInt16(kVK_ANSI_0), shift: false, characters: "0", unshifted: "0")
      case "1": return .init(keyCode: UInt16(kVK_ANSI_1), shift: false, characters: "1", unshifted: "1")
      case "2": return .init(keyCode: UInt16(kVK_ANSI_2), shift: false, characters: "2", unshifted: "2")
      case "3": return .init(keyCode: UInt16(kVK_ANSI_3), shift: false, characters: "3", unshifted: "3")
      case "4": return .init(keyCode: UInt16(kVK_ANSI_4), shift: false, characters: "4", unshifted: "4")
      case "5": return .init(keyCode: UInt16(kVK_ANSI_5), shift: false, characters: "5", unshifted: "5")
      case "6": return .init(keyCode: UInt16(kVK_ANSI_6), shift: false, characters: "6", unshifted: "6")
      case "7": return .init(keyCode: UInt16(kVK_ANSI_7), shift: false, characters: "7", unshifted: "7")
      case "8": return .init(keyCode: UInt16(kVK_ANSI_8), shift: false, characters: "8", unshifted: "8")
      case "9": return .init(keyCode: UInt16(kVK_ANSI_9), shift: false, characters: "9", unshifted: "9")
      case "!": return .init(keyCode: UInt16(kVK_ANSI_1), shift: true, characters: "!", unshifted: "1")
      case "@": return .init(keyCode: UInt16(kVK_ANSI_2), shift: true, characters: "@", unshifted: "2")
      case "#": return .init(keyCode: UInt16(kVK_ANSI_3), shift: true, characters: "#", unshifted: "3")
      case "$": return .init(keyCode: UInt16(kVK_ANSI_4), shift: true, characters: "$", unshifted: "4")
      case "%": return .init(keyCode: UInt16(kVK_ANSI_5), shift: true, characters: "%", unshifted: "5")
      case "^": return .init(keyCode: UInt16(kVK_ANSI_6), shift: true, characters: "^", unshifted: "6")
      case "&": return .init(keyCode: UInt16(kVK_ANSI_7), shift: true, characters: "&", unshifted: "7")
      case "*": return .init(keyCode: UInt16(kVK_ANSI_8), shift: true, characters: "*", unshifted: "8")
      case "(": return .init(keyCode: UInt16(kVK_ANSI_9), shift: true, characters: "(", unshifted: "9")
      case ")": return .init(keyCode: UInt16(kVK_ANSI_0), shift: true, characters: ")", unshifted: "0")

      // Punctuation
      case "-": return .init(keyCode: UInt16(kVK_ANSI_Minus), shift: false, characters: "-", unshifted: "-")
      case "_": return .init(keyCode: UInt16(kVK_ANSI_Minus), shift: true, characters: "_", unshifted: "-")
      case "=": return .init(keyCode: UInt16(kVK_ANSI_Equal), shift: false, characters: "=", unshifted: "=")
      case "+": return .init(keyCode: UInt16(kVK_ANSI_Equal), shift: true, characters: "+", unshifted: "=")
      case "[": return .init(keyCode: UInt16(kVK_ANSI_LeftBracket), shift: false, characters: "[", unshifted: "[")
      case "{": return .init(keyCode: UInt16(kVK_ANSI_LeftBracket), shift: true, characters: "{", unshifted: "[")
      case "]": return .init(keyCode: UInt16(kVK_ANSI_RightBracket), shift: false, characters: "]", unshifted: "]")
      case "}": return .init(keyCode: UInt16(kVK_ANSI_RightBracket), shift: true, characters: "}", unshifted: "]")
      case "\\": return .init(keyCode: UInt16(kVK_ANSI_Backslash), shift: false, characters: "\\", unshifted: "\\")
      case "|": return .init(keyCode: UInt16(kVK_ANSI_Backslash), shift: true, characters: "|", unshifted: "\\")
      case ";": return .init(keyCode: UInt16(kVK_ANSI_Semicolon), shift: false, characters: ";", unshifted: ";")
      case ":": return .init(keyCode: UInt16(kVK_ANSI_Semicolon), shift: true, characters: ":", unshifted: ";")
      case "'": return .init(keyCode: UInt16(kVK_ANSI_Quote), shift: false, characters: "'", unshifted: "'")
      case "\"": return .init(keyCode: UInt16(kVK_ANSI_Quote), shift: true, characters: "\"", unshifted: "'")
      case ",": return .init(keyCode: UInt16(kVK_ANSI_Comma), shift: false, characters: ",", unshifted: ",")
      case "<": return .init(keyCode: UInt16(kVK_ANSI_Comma), shift: true, characters: "<", unshifted: ",")
      case ".": return .init(keyCode: UInt16(kVK_ANSI_Period), shift: false, characters: ".", unshifted: ".")
      case ">": return .init(keyCode: UInt16(kVK_ANSI_Period), shift: true, characters: ">", unshifted: ".")
      case "/": return .init(keyCode: UInt16(kVK_ANSI_Slash), shift: false, characters: "/", unshifted: "/")
      case "?": return .init(keyCode: UInt16(kVK_ANSI_Slash), shift: true, characters: "?", unshifted: "/")
      case "`": return .init(keyCode: UInt16(kVK_ANSI_Grave), shift: false, characters: "`", unshifted: "`")
      case "~": return .init(keyCode: UInt16(kVK_ANSI_Grave), shift: true, characters: "~", unshifted: "`")

      default:
        return nil
      }
    #else
      return nil
    #endif
  }

  /// Plans a sequence of USB HID keystrokes for `text`, normalizing `\r\n` -> `\n`
  /// and returning the count of skipped non-ASCII characters (e.g. CJK/emoji).
  static func plan(for text: String) -> (strokes: [MacOSVMKeystroke], skippedCount: Int) {
    let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
    var strokes: [MacOSVMKeystroke] = []
    strokes.reserveCapacity(normalized.count)
    var skipped = 0
    for ch in normalized {
      if let stroke = map(character: ch) {
        strokes.append(stroke)
      } else {
        skipped += 1
      }
    }
    return (strokes, skipped)
  }
}

// MARK: - VZVirtioSocket (vsock) Clipboard Wire Protocol & Zero-Dependency Guest Helper

enum MacOSVMClipboardWire {
  /// Host vsock listener port for Tier 4 macOS VM clipboard bridge (isolated off-network bus).
  static let defaultPort: UInt32 = 59_001
  /// Maximum single clipboard text transfer (2 MiB).
  static let maxPayloadBytes = 2 * 1024 * 1024

  struct GuestMessage: Codable, Equatable, Sendable {
    /// `"poll"` (heartbeat + fetch pending host text) or `"put"` (guest clipboard changed).
    let t: String
    /// Optional Base64-encoded UTF-8 text when `t == "put"`.
    let b: String?
  }

  struct HostReply: Codable, Equatable, Sendable {
    /// `"ok"` (no host update) or `"set"` (apply `b` to guest pasteboard).
    let t: String
    /// Optional Base64-encoded UTF-8 text when `t == "set"`.
    let b: String?
  }

  static func encodeFrame<T: Encodable>(_ value: T) throws -> Data {
    let payload = try JSONEncoder().encode(value)
    let header = String(format: "%08x", payload.count)
    var out = Data(header.utf8)
    out.append(payload)
    return out
  }

  static func decodeLengthHeader(_ header: Data) -> Int? {
    guard header.count == 8,
      let str = String(data: header, encoding: .ascii),
      let length = Int(str, radix: 16),
      length >= 0,
      length <= maxPayloadBytes + 1024
    else {
      return nil
    }
    return length
  }

  /// Builds the exact 12-byte packed Darwin `struct sockaddr_vm` for `AF_VSOCK = 40`,
  /// `VMADDR_CID_HOST = 2`, and `port` in little-endian host byte order.
  static func darwinSockaddrVMData(port: UInt32 = defaultPort, cid: UInt32 = 2) -> Data {
    var bytes = [UInt8](repeating: 0, count: 12)
    bytes[0] = 12  // svm_len
    bytes[1] = 40  // AF_VSOCK
    // bytes[2..3] = svm_reserved1 (0)
    bytes[4] = UInt8(truncatingIfNeeded: port)
    bytes[5] = UInt8(truncatingIfNeeded: port >> 8)
    bytes[6] = UInt8(truncatingIfNeeded: port >> 16)
    bytes[7] = UInt8(truncatingIfNeeded: port >> 24)
    bytes[8] = UInt8(truncatingIfNeeded: cid)
    bytes[9] = UInt8(truncatingIfNeeded: cid >> 8)
    bytes[10] = UInt8(truncatingIfNeeded: cid >> 16)
    bytes[11] = UInt8(truncatingIfNeeded: cid >> 24)
    return Data(bytes)
  }

  /// Zero-dependency JXA (`/usr/bin/osascript -l JavaScript`) daemon that runs inside
  /// a fresh macOS guest without Xcode, Python, or network access. Connects over Apple's
  /// `AF_VSOCK` memory bus to `VMADDR_CID_HOST` and bridges `NSPasteboard.generalPasteboard`
  /// with full UTF-8 (Chinese / code / emoji) fidelity.
  static func guestJXAScript(port: UInt32 = defaultPort) -> String {
    let addrB64 = darwinSockaddrVMData(port: port).base64EncodedString()
    return """
      ObjC.import("Foundation");
      ObjC.import("AppKit");
      ObjC.bindFunction("socket",["int",["int","int","int"]]);
      ObjC.bindFunction("connect",["int",["int","void *","int"]]);
      ObjC.bindFunction("setsockopt",["int",["int","int","int","void *","int"]]);
      ObjC.bindFunction("close",["int",["int"]]);
      var A=$.NSData.alloc.initWithBase64EncodedStringOptions("\(addrB64)",0);
      var ONE=$.NSData.alloc.initWithBase64EncodedStringOptions("AQAAAA==",0);
      var pb=$.NSPasteboard.generalPasteboard;
      var lc=pb.changeCount;
      function rd(fh,n){
        var out=$.NSMutableData.dataWithCapacity(n);
        while(out.length<n){
          var c=fh.readDataOfLength(n-out.length);
          if(!c||c.length===0)return null;
          out.appendData(c);
        }
        return out;
      }
      function wr(fh,obj){
        var d=$(JSON.stringify(obj)).dataUsingEncoding(4);
        var h=$(("00000000"+d.length.toString(16)).slice(-8)).dataUsingEncoding(4);
        fh.writeData(h);
        fh.writeData(d);
      }
      while(true){
        try{
          var fd=$.socket(40,1,0);
          if(fd<0){$.NSThread.sleepForTimeInterval(1);continue;}
          $.setsockopt(fd,0xffff,0x1022,ONE.bytes,4);
          if($.connect(fd,A.bytes,12)!==0){$.close(fd);$.NSThread.sleepForTimeInterval(1);continue;}
          var fh=$.NSFileHandle.alloc.initWithFileDescriptorCloseOnDealloc(fd,true);
          while(true){
            var msg={t:"poll"};
            var cc=pb.changeCount;
            if(cc!==lc){
              lc=cc;
              var s=pb.stringForType($.NSPasteboardTypeString);
              if(s&&!s.isNil()){
                var raw=s.dataUsingEncoding(4);
                if(raw&&raw.length<=2097152){
                  msg={t:"put",b:ObjC.unwrap(raw.base64EncodedStringWithOptions(0))};
                }
              }
            }
            wr(fh,msg);
            var hd=rd(fh,8);
            if(!hd)break;
            var len=parseInt(ObjC.unwrap($.NSString.alloc.initWithDataEncoding(hd,4)),16);
            if(!(len>=0&&len<=2200000))break;
            var bd=len>0?rd(fh,len):$.NSData.data;
            if(!bd)break;
            var rep=JSON.parse(ObjC.unwrap($.NSString.alloc.initWithDataEncoding(bd,4)));
            if(rep&&rep.t==="set"&&typeof rep.b==="string"){
              var dec=$.NSData.alloc.initWithBase64EncodedStringOptions(rep.b,0);
              if(dec){
                var ns=$.NSString.alloc.initWithDataEncoding(dec,4);
                if(ns&&!ns.isNil()){
                  pb.clearContents;
                  pb.setStringForType(ns,$.NSPasteboardTypeString);
                  lc=pb.changeCount;
                }
              }
            }
            $.NSThread.sleepForTimeInterval(0.3);
          }
          try{fh.closeFile;}catch(e){}
        }catch(e){
          console.log("agentc-clipboard error:",String(e));
        }
        $.NSThread.sleepForTimeInterval(1);
      }
      """
  }

  /// Native double-clickable macOS `.app` installer bundle name inside
  /// `/Volumes/My Shared Files/agentc-tools/` (ASCII filename avoids VirtioFS Unicode NFD/NFC issues).
  static let guestInstallerAppName = "Enable Clipboard Sync.app"

  /// Short guest Terminal command invoking the native installer script directly (fallback).
  static let guestToolsInstallCommand =
    "sh \"/Volumes/My Shared Files/agentc-tools/\(guestInstallerAppName)/Contents/MacOS/run\"\n"

  /// Materializes a clean, native macOS `.app` bundle (`启用剪贴板同步.app`) inside
  /// the read-only `agentc-tools` VirtioFS share (`/Volumes/My Shared Files/agentc-tools`).
  /// Double-clicking it in Finder silently installs & starts the `vsock` clipboard LaunchAgent
  /// with zero Terminal windows and displays a native macOS confirmation alert.
  static func materializeGuestTools(in directory: URL, port: UInt32 = defaultPort) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)

    // Remove legacy raw `.command` / loose `clipboard.js` files so Finder stays spotless.
    for legacy in ["install-clipboard.command", "clipboard.js"] {
      let legacyURL = directory.appendingPathComponent(legacy)
      if fm.fileExists(atPath: legacyURL.path) {
        try? fm.removeItem(at: legacyURL)
      }
    }

    let appURL = directory.appendingPathComponent(guestInstallerAppName, isDirectory: true)
    let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
    let macosURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
    let resourcesURL = contentsURL.appendingPathComponent("Resources", isDirectory: true)
    try fm.createDirectory(at: macosURL, withIntermediateDirectories: true)
    try fm.createDirectory(at: resourcesURL, withIntermediateDirectories: true)

    // Bundle the zero-dependency JXA vsock clipboard daemon inside Resources/.
    let jsURL = resourcesURL.appendingPathComponent("clipboard.js")
    try Data(guestJXAScript(port: port).utf8).write(to: jsURL, options: .atomic)

    // Reuse host agentc.app icon when available so the installer looks completely native in Finder.
    let hostIconCandidates = [
      URL(fileURLWithPath: "/Applications/agentc.app/Contents/Resources/AppIcon.icns"),
      Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/AppIcon.icns"),
    ]
    let destIconURL = resourcesURL.appendingPathComponent("AppIcon.icns")
    for candidate in hostIconCandidates where fm.fileExists(atPath: candidate.path) {
      if fm.fileExists(atPath: destIconURL.path) {
        try? fm.removeItem(at: destIconURL)
      }
      try? fm.copyItem(at: candidate, to: destIconURL)
      break
    }

    let infoPlist = """
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>CFBundleName</key><string>启用剪贴板同步</string>
        <key>CFBundleDisplayName</key><string>启用剪贴板同步</string>
        <key>CFBundleIdentifier</key><string>sb.lao.agentc.clipboard-installer</string>
        <key>CFBundleVersion</key><string>1</string>
        <key>CFBundleShortVersionString</key><string>1.0</string>
        <key>CFBundlePackageType</key><string>APPL</string>
        <key>CFBundleExecutable</key><string>run</string>
        <key>CFBundleIconFile</key><string>AppIcon</string>
        <key>LSUIElement</key><true/>
      </dict>
      </plist>
      """
    try Data(infoPlist.utf8).write(
      to: contentsURL.appendingPathComponent("Info.plist"), options: .atomic)

    let launcher = """
      #!/bin/zsh
      set -e
      APP_CONTENTS="$(cd "$(dirname "$0")/.." && pwd)"
      APP_DIR="$HOME/Library/Application Support/agentc"
      AGENTS_DIR="$HOME/Library/LaunchAgents"
      PLIST="$AGENTS_DIR/sb.lao.agentc.clipboard.plist"

      mkdir -p "$APP_DIR" "$AGENTS_DIR"
      cp "$APP_CONTENTS/Resources/clipboard.js" "$APP_DIR/clipboard.js"

      cat > "$PLIST" <<EOF
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key><string>sb.lao.agentc.clipboard</string>
        <key>ProgramArguments</key>
        <array>
          <string>/usr/bin/osascript</string>
          <string>-l</string>
          <string>JavaScript</string>
          <string>$APP_DIR/clipboard.js</string>
        </array>
        <key>RunAtLoad</key><true/>
        <key>KeepAlive</key><true/>
        <key>StandardOutPath</key><string>/tmp/agentc-clipboard.log</string>
        <key>StandardErrorPath</key><string>/tmp/agentc-clipboard.log</string>
      </dict>
      </plist>
      EOF

      launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
      launchctl bootstrap "gui/$(id -u)" "$PLIST"

      /usr/bin/osascript -e 'display alert "剪贴板同步已启用" message "已连接到宿主机 agentc 隔离通道，支持中文与代码无缝同步，后续每次开机将自动启用。" buttons {"好"} default button 1' >/dev/null 2>&1 || true
      """
    let runURL = macosURL.appendingPathComponent("run")
    try Data(launcher.utf8).write(to: runURL, options: .atomic)
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runURL.path)
  }

  /// Self-contained macOS guest Terminal one-liner that installs `clipboard.js` and
  /// registers a user `LaunchAgent` so clipboard sync auto-starts on every login.
  static func guestInstallOneLiner(port: UInt32 = defaultPort) -> String {
    let scriptB64 = Data(guestJXAScript(port: port).utf8).base64EncodedString()
    let plist = """
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0"><dict>
      <key>Label</key><string>sb.lao.agentc.clipboard</string>
      <key>ProgramArguments</key><array><string>/usr/bin/osascript</string><string>-l</string><string>JavaScript</string><string>__JS__</string></array>
      <key>RunAtLoad</key><true/>
      <key>KeepAlive</key><true/>
      </dict></plist>
      """
    let plistB64 = Data(plist.utf8).base64EncodedString()
    return "D=\"$HOME/Library/Application Support/agentc\";P=\"$HOME/Library/LaunchAgents/sb.lao.agentc.clipboard.plist\";mkdir -p \"$D\" \"$HOME/Library/LaunchAgents\";echo \"\(scriptB64)\"|base64 -d>\"$D/clipboard.js\";echo \"\(plistB64)\"|base64 -d|sed \"s|__JS__|$D/clipboard.js|g\">\"$P\";launchctl bootout gui/$(id -u) \"$P\" 2>/dev/null;launchctl bootstrap gui/$(id -u) \"$P\" && echo agentc-clipboard-ready\n"
  }
}

// MARK: - Host VZVirtioSocket Clipboard Bridge

#if os(macOS) && arch(arm64) && canImport(AppKit) && canImport(Virtualization)
  @MainActor
  @Observable
  final class MacOSVMClipboardBridge: NSObject, VZVirtioSocketListenerDelegate {
    private final class SocketBox: @unchecked Sendable {
      let id = UUID()
      let connection: VZVirtioSocketConnection
      init(_ connection: VZVirtioSocketConnection) {
        self.connection = connection
      }
    }

    private struct SharedState {
      var autoSyncEnabled: Bool = false
      var pendingHostText: String? = nil
      var lastSyncedText: String? = nil
      var activeSockets: [UUID: SocketBox] = [:]
    }

    private let state = Mutex(SharedState())
    private var listener: VZVirtioSocketListener?
    private weak var socketDevice: VZVirtioSocketDevice?
    private var hostPollTimer: Timer?
    private var lastObservedHostChangeCount: Int = NSPasteboard.general.changeCount

    /// True while the macOS guest clipboard helper is actively connected over `vsock`.
    private(set) var isGuestHelperConnected: Bool = false
    /// Privacy-by-default OFF: host clipboard never auto-syncs until user enables it.
    private(set) var autoSyncEnabled: Bool = false
    /// Short feedback banner shown after one-shot push or sync updates.
    private(set) var lastTransferNote: String?

    func attach(to virtualMachine: VZVirtualMachine) {
      guard let device = virtualMachine.socketDevices.first as? VZVirtioSocketDevice else {
        return
      }
      let listener = VZVirtioSocketListener()
      listener.delegate = self
      device.setSocketListener(listener, forPort: MacOSVMClipboardWire.defaultPort)
      self.listener = listener
      self.socketDevice = device
    }

    func stop() {
      hostPollTimer?.invalidate()
      hostPollTimer = nil
      socketDevice?.removeSocketListener(forPort: MacOSVMClipboardWire.defaultPort)
      listener = nil
      socketDevice = nil
      let socketsToClose: [SocketBox] = state.withLock { st in
        let boxes = Array(st.activeSockets.values)
        st.activeSockets.removeAll()
        st.pendingHostText = nil
        return boxes
      }
      for box in socketsToClose {
        box.connection.close()
      }
      isGuestHelperConnected = false
    }

    func setAutoSync(_ enabled: Bool) {
      autoSyncEnabled = enabled
      state.withLock { $0.autoSyncEnabled = enabled }
      lastObservedHostChangeCount = NSPasteboard.general.changeCount
      if enabled {
        startHostPasteboardWatcher()
        // Immediately mirror current host clipboard when user turns sync ON.
        _ = pushHostClipboardOnce(silent: true)
      } else {
        hostPollTimer?.invalidate()
        hostPollTimer = nil
      }
    }

    /// Explicitly pushes the current host clipboard UTF-8 string to the guest once,
    /// even when continuous auto-sync is OFF.
    @discardableResult
    func pushHostClipboardOnce(silent: Bool = false) -> Bool {
      guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
        if !silent { lastTransferNote = "宿主机剪贴板为空" }
        return false
      }
      let utf8Count = text.utf8.count
      guard utf8Count <= MacOSVMClipboardWire.maxPayloadBytes else {
        if !silent { lastTransferNote = "剪贴板超过 2 MB 限制" }
        return false
      }
      state.withLock {
        $0.pendingHostText = text
        $0.lastSyncedText = text
      }
      lastObservedHostChangeCount = NSPasteboard.general.changeCount
      if !silent {
        lastTransferNote = isGuestHelperConnected
          ? "已推送 \(text.count) 字到虚拟 Mac，直接 ⌘V 粘贴"
          : "请先在虚拟 Mac 安装剪贴板助手"
      }
      return true
    }

    private func startHostPasteboardWatcher() {
      hostPollTimer?.invalidate()
      let timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
        Task { @MainActor [weak self] in
          self?.pollHostPasteboard()
        }
      }
      hostPollTimer = timer
    }

    private func pollHostPasteboard() {
      guard autoSyncEnabled else { return }
      let pb = NSPasteboard.general
      guard pb.changeCount != lastObservedHostChangeCount else { return }
      lastObservedHostChangeCount = pb.changeCount
      guard let text = pb.string(forType: .string),
        !text.isEmpty,
        text.utf8.count <= MacOSVMClipboardWire.maxPayloadBytes
      else { return }
      state.withLock { st in
        guard st.lastSyncedText != text else { return }
        st.lastSyncedText = text
        st.pendingHostText = text
      }
    }

    private func applyGuestClipboardToHost(_ text: String) {
      let pb = NSPasteboard.general
      pb.clearContents()
      pb.setString(text, forType: .string)
      lastObservedHostChangeCount = pb.changeCount
      lastTransferNote = "已从虚拟 Mac 同步 \(text.count) 字"
    }

    // MARK: - VZVirtioSocketListenerDelegate

    nonisolated func listener(
      _ listener: VZVirtioSocketListener,
      shouldAcceptNewConnection connection: VZVirtioSocketConnection,
      from socketDevice: VZVirtioSocketDevice
    ) -> Bool {
      let box = SocketBox(connection)
      let fd = connection.fileDescriptor
      let connected = state.withLock { st -> Bool in
        st.activeSockets[box.id] = box
        return !st.activeSockets.isEmpty
      }
      Task { @MainActor [weak self] in
        self?.isGuestHelperConnected = connected
      }

      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        self?.serveConnection(fd: fd, box: box)
      }
      return true
    }

    private nonisolated func serveConnection(fd: Int32, box: SocketBox) {
      defer {
        box.connection.close()
        let connected = state.withLock { st -> Bool in
          st.activeSockets.removeValue(forKey: box.id)
          return !st.activeSockets.isEmpty
        }
        Task { @MainActor [weak self] in
          self?.isGuestHelperConnected = connected
        }
      }

      // Virtualization.framework frequently delivers VZVirtioSocketConnection's
      // fileDescriptor in O_NONBLOCK mode. Clear O_NONBLOCK and also handle
      // EAGAIN/EWOULDBLOCK via poll() so blocking framed reads never spuriously abort.
      let flags = fcntl(fd, F_GETFL, 0)
      if flags >= 0, (flags & O_NONBLOCK) != 0 {
        _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
      }
      var one: Int32 = 1
      _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

      while let header = Self.readExact(fd: fd, count: 8),
        let length = MacOSVMClipboardWire.decodeLengthHeader(header)
      {
        guard let body = length > 0 ? Self.readExact(fd: fd, count: length) : Data(),
          let message = try? JSONDecoder().decode(MacOSVMClipboardWire.GuestMessage.self, from: body)
        else {
          break
        }

        var guestTextToApply: String? = nil
        let reply: MacOSVMClipboardWire.HostReply = state.withLock { st in
          if let pending = st.pendingHostText {
            st.pendingHostText = nil
            return .init(t: "set", b: Data(pending.utf8).base64EncodedString())
          }
          if message.t == "put", st.autoSyncEnabled,
            let b64 = message.b,
            let decoded = Data(base64Encoded: b64),
            decoded.count <= MacOSVMClipboardWire.maxPayloadBytes,
            let text = String(data: decoded, encoding: .utf8),
            !text.isEmpty,
            st.lastSyncedText != text
          {
            st.lastSyncedText = text
            guestTextToApply = text
          }
          return .init(t: "ok", b: nil)
        }

        if let text = guestTextToApply {
          Task { @MainActor [weak self] in
            self?.applyGuestClipboardToHost(text)
          }
        }

        guard let frame = try? MacOSVMClipboardWire.encodeFrame(reply),
          Self.writeAll(fd: fd, data: frame)
        else {
          break
        }
      }
    }

    nonisolated static func readExact(fd: Int32, count: Int) -> Data? {
      guard count > 0 else { return Data() }
      var buffer = [UInt8](repeating: 0, count: count)
      var offset = 0
      while offset < count {
        let n = buffer.withUnsafeMutableBytes { ptr in
          Darwin.read(fd, ptr.baseAddress!.advanced(by: offset), count - offset)
        }
        if n > 0 {
          offset += n
        } else if n == 0 {
          return nil
        } else if errno == EINTR {
          continue
        } else if errno == EAGAIN || errno == EWOULDBLOCK {
          var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
          let rc = Darwin.poll(&pfd, 1, 5000)
          if rc < 0 && errno != EINTR { return nil }
          if (pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 { return nil }
          continue
        } else {
          return nil
        }
      }
      return Data(buffer)
    }

    nonisolated static func writeAll(fd: Int32, data: Data) -> Bool {
      var offset = 0
      let total = data.count
      return data.withUnsafeBytes { ptr in
        guard let base = ptr.baseAddress else { return true }
        while offset < total {
          let n = Darwin.write(fd, base.advanced(by: offset), total - offset)
          if n > 0 {
            offset += n
          } else if n < 0 && errno == EINTR {
            continue
          } else if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let rc = Darwin.poll(&pfd, 1, 5000)
            if rc < 0 && errno != EINTR { return false }
            if (pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 { return false }
            continue
          } else {
            return false
          }
        }
        return true
      }
    }
  }
#endif
