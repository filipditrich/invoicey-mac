import Foundation

/// When a replicated File Provider should pull remote bytes, and where to stage them.
public enum FileProviderHydration: Sendable {
  /// Dataless or 0-byte placeholders must fetch. A hash match on real bytes does not.
  public static func shouldFetchContent(
    isDirectory: Bool,
    suppliedContentURL: URL?,
    expectedSHA256: String?
  ) -> Bool {
    if isDirectory {
      return false
    }
    guard let url = suppliedContentURL else {
      return true
    }
    guard FileManager.default.fileExists(atPath: url.path) else {
      return true
    }
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    if size == 0 {
      return true
    }
    guard let expectedSHA256, !expectedSHA256.isEmpty else {
      return false
    }
    return !SHA256File.shouldSkipDownload(at: url, expectedSHA256: expectedSHA256)
  }

  /// A materialized 0-byte copy of an invoice is never real content: every
  /// stored PDF or ISDOC has bytes. macOS treats such a copy as downloaded and
  /// never calls `fetchContents`, so it must be evicted back to a placeholder.
  public static func shouldEvictEmptyCopy(_ copy: LocalCopy) -> Bool {
    !copy.isDataless && copy.byteSize == 0
  }

  /// Unique folder so two PDFs never share a staging path.
  public static func stagingFileURL(
    in root: URL,
    filename: String,
    unique: String = UUID().uuidString
  ) -> URL {
    root.appendingPathComponent(unique, isDirectory: true)
      .appendingPathComponent(filename)
  }
}

/// What is on disk for one File Provider item.
public struct LocalCopy: Sendable, Equatable {
  /// `SF_DATALESS`: a placeholder whose bytes macOS fetches on open.
  public var isDataless: Bool
  public var byteSize: Int

  public init(isDataless: Bool, byteSize: Int) {
    self.isDataless = isDataless
    self.byteSize = byteSize
  }

  /// Reads flags without opening the file, so a placeholder is not downloaded.
  public static func inspect(_ url: URL) -> LocalCopy? {
    var info = stat()
    guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
      return nil
    }
    return LocalCopy(
      isDataless: (info.st_flags & UInt32(SF_DATALESS)) != 0,
      byteSize: Int(info.st_size)
    )
  }
}
