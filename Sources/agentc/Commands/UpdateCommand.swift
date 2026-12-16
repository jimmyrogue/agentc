import ArgumentParser

#if os(macOS)
  import Foundation
#endif

struct UpdateCommand: AsyncParsableCommand, LoggedCommand {
  @OptionGroup var logging: LoggingOptions

  @Flag(name: .long, help: "Check whether a newer version is available without installing.")
  var check = false

  @Flag(name: .long, help: "Force reinstall the latest release even if already up to date.")
  var force = false

  static let configuration = CommandConfiguration(
    commandName: "update",
    abstract: "Check for and install agentc updates"
  )

  func run() async throws {
    #if os(macOS)
      AppUpdater.cleanupPreviousAppBackup()
      let current = AppUpdater.currentVersionInfo()
      print("Current version: \(current.version) (build \(current.build), sha \(current.gitSHA))")
      print("Checking for updates...")

      let manifest = try await AppUpdater.fetchManifest()
      let hasUpdate = AppUpdater.isNewer(
        manifest,
        currentVersion: current.version,
        currentBuild: current.build,
        currentGitSHA: current.gitSHA
      )

      if !hasUpdate && !force {
        print("agentc is already up to date (\(manifest.displayVersion)).")
        return
      }

      print("Available version: \(manifest.displayVersion) (build \(manifest.build), sha \(manifest.gitSHA))")
      if let notes = manifest.notes, !notes.isEmpty {
        print("\nChanges:\n\(notes)\n")
      }

      if check {
        return
      }

      let installedURL = try await AppUpdater.downloadAndInstall(manifest) { progress, stage in
        let pct = Int((progress * 100).rounded())
        let label: String
        switch stage {
        case "downloading": label = "Downloading"
        case "verifying": label = "Verifying SHA-256"
        case "extracting": label = "Extracting"
        case "installing": label = "Installing"
        default: label = "Done"
        }
        FileHandle.standardError.write(Data("\r  \(label)... \(pct)%   ".utf8))
      }
      FileHandle.standardError.write(Data("\n".utf8))
      print("Updated agentc at \(installedURL.path).")
      print("Active VM sessions were left untouched. Reopen agentc.app if GUI is running.")
    #else
      throw ValidationError("`agentc update` is currently supported on macOS only.")
    #endif
  }
}
