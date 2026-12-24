#if ContainerRuntimeAppleContainer
  import AgentIsolation
  import Foundation
  import Testing

  @testable import AgentIsolationAppleContainerRuntime

  @Suite("IngestDirectoryStore")
  struct IngestDirectoryStoreTests {
    private func makeTempRoot() throws -> URL {
      let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("ingest-store-tests-\(UUID().uuidString.lowercased())")
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      return url
    }

    private func setModificationDate(_ date: Date, at url: URL) throws {
      try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    @Test("sweep removes stale ingest directories and is idempotent")
    func sweepRemovesStale() throws {
      let root = try makeTempRoot()
      defer { try? FileManager.default.removeItem(at: root) }

      let stale = root.appendingPathComponent(UUID().uuidString)
      try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
      let tmpFile = stale.appendingPathComponent(".tmp-abc")
      try Data("partial".utf8).write(to: tmpFile)

      let now = Date()
      let old = now.addingTimeInterval(-7200)
      try setModificationDate(old, at: tmpFile)
      try setModificationDate(old, at: stale)

      let store = IngestDirectoryStore(root: root, staleAge: 3600)
      #expect(store.sweep(now: now) == 1)
      #expect(!FileManager.default.fileExists(atPath: stale.path))
      #expect(store.sweep(now: now) == 0)
    }

    @Test("sweep preserves ingest directory when a child file was recently written")
    func sweepPreservesActiveDownload() throws {
      let root = try makeTempRoot()
      defer { try? FileManager.default.removeItem(at: root) }

      let active = root.appendingPathComponent(UUID().uuidString)
      try FileManager.default.createDirectory(at: active, withIntermediateDirectories: true)
      let tmpFile = active.appendingPathComponent(".tmp-live")
      try Data("downloading".utf8).write(to: tmpFile)

      let now = Date()
      try setModificationDate(now.addingTimeInterval(-7200), at: active)
      try setModificationDate(now.addingTimeInterval(-60), at: tmpFile)

      let store = IngestDirectoryStore(root: root, staleAge: 3600)
      #expect(store.sweep(now: now) == 0)
      #expect(FileManager.default.fileExists(atPath: active.path))
    }

    @Test("sweep returns zero when ingest root does not exist")
    func sweepMissingRoot() {
      let missing = FileManager.default.temporaryDirectory
        .appendingPathComponent("ingest-missing-\(UUID().uuidString.lowercased())")
      let store = IngestDirectoryStore(root: missing, staleAge: 3600)
      #expect(store.sweep() == 0)
    }

    @Test("rootfsCacheEnabled defaults to true with bounded LRU cache")
    func rootfsCacheDefaultsOnWithBoundedLRU() {
      let config = ContainerRuntimeConfiguration(storagePath: "/unused")
      #expect(config.rootfsCacheEnabled == true)
      #expect(RootFSCache.defaultMaxEntries == 2)
    }
  }
#endif
