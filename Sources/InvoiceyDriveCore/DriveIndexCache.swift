import Darwin
import Foundation

public struct DriveIndexSnapshot: Codable, Sendable, Equatable {
  public var etag: String
  public var index: DriveIndex
  public var fetchedAt: Date

  public init(etag: String, index: DriveIndex, fetchedAt: Date) {
    self.etag = etag
    self.index = index
    self.fetchedAt = fetchedAt
  }
}

/// One index fetch shared by the menu-bar app and the File Provider.
public struct DriveIndexCache: Sendable {
  public var directory: URL
  public var pollInterval: TimeInterval

  public init(directory: URL, pollInterval: TimeInterval = DriveConstants.pollInterval) {
    self.directory = directory
    self.pollInterval = pollInterval
  }

  public static func standard() throws -> DriveIndexCache {
    DriveIndexCache(directory: try DriveConstants.sharedSupportDirectory())
  }

  /// `force` is Sync now, wake, and launch. A plain poll revalidates once the
  /// last copy is older than the poll interval minus a minute, so the timer
  /// cannot land inside its own freshness window. The File Provider passes
  /// `force: false` and reads that copy instead of calling the API again.
  public func fetch(client: DriveClient, force: Bool, now: Date = Date()) async throws -> DriveIndex {
    try await withLock {
      let cached = try load()
      if !force, let cached, now.timeIntervalSince(cached.fetchedAt) < reuseInterval {
        return cached.index
      }
      let validator = cached?.etag
      switch try await client.fetchIndex(ifNoneMatch: validator) {
      case .notModified(let etag):
        guard let cached else {
          switch try await client.fetchIndex(ifNoneMatch: nil) {
          case .fetched(let index, let freshEtag):
            try save(DriveIndexSnapshot(etag: freshEtag, index: index, fetchedAt: now))
            return index
          case .notModified:
            throw DriveError.httpStatus(304, "Index not modified and no cached copy exists.")
          }
        }
        let snapshot = DriveIndexSnapshot(
          etag: etag.isEmpty ? cached.etag : etag,
          index: cached.index,
          fetchedAt: now
        )
        try save(snapshot)
        return cached.index
      case .fetched(let index, let etag):
        try save(DriveIndexSnapshot(etag: etag, index: index, fetchedAt: now))
        return index
      }
    }
  }

  func load() throws -> DriveIndexSnapshot? {
    let url = snapshotURL
    guard FileManager.default.fileExists(atPath: url.path) else {
      return nil
    }
    let data = try Data(contentsOf: url)
    return try DriveJSON.decoder().decode(DriveIndexSnapshot.self, from: data)
  }

  func save(_ snapshot: DriveIndexSnapshot) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let data = try DriveJSON.encoder().encode(snapshot)
    try data.write(to: snapshotURL, options: [.atomic])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: snapshotURL.path)
  }

  var snapshotURL: URL {
    /** v2: an older app's cache lacks byte sizes, and its ETag would answer 304 */
    directory.appendingPathComponent("index-cache-v2.json", isDirectory: false)
  }

  var lockURL: URL {
    directory.appendingPathComponent("index-cache.lock", isDirectory: false)
  }

  /// Shorter than `pollInterval` so a timer fired on that cadence still revalidates.
  var reuseInterval: TimeInterval {
    max(pollInterval - 60, 60)
  }

  private func withLock<T>(_ body: () async throws -> T) async throws -> T {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
    if fd < 0 {
      throw DriveError.usage("Could not open the Drive index lock.")
    }
    if flock(fd, LOCK_EX) != 0 {
      close(fd)
      throw DriveError.usage("Could not lock the Drive index cache.")
    }
    defer {
      flock(fd, LOCK_UN)
      close(fd)
    }
    return try await body()
  }
}
