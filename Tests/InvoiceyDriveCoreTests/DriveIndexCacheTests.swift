import Foundation
import InvoiceyDriveCore
import Testing

final class ScriptedDriveHTTP: @unchecked Sendable {
  var steps: [(status: Int, headers: [String: String], body: Data)]
  private(set) var requests: [URLRequest] = []

  init(steps: [(status: Int, headers: [String: String], body: Data)]) {
    self.steps = steps
  }

  func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
    requests.append(request)
    let step = steps.removeFirst()
    let url = request.url ?? URL(string: "https://invoicey.app/api/drive/index")!
    let response = HTTPURLResponse(
      url: url,
      statusCode: step.status,
      httpVersion: "HTTP/1.1",
      headerFields: step.headers
    )!
    return (step.body, response)
  }
}

private let emptyIndex = Data(
  #"{"generatedAt":"2026-09-28T09:00:00Z","items":[]}"#.utf8
)

struct DriveIndexCacheTests {
  @Test func pollIntervalOutlastsNeonSuspend() {
    #expect(DriveConstants.pollInterval > 5 * 60)
  }

  @Test func secondCallerReusesTheCacheUntilTheIntervalElapses() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let http = ScriptedDriveHTTP(steps: [
      (200, ["ETag": "\"drv1-a\""], emptyIndex),
      (304, ["ETag": "\"drv1-a\""], Data()),
    ])
    let client = DriveClient(
      baseURL: URL(string: "https://invoicey.app")!,
      token: "device"
    ) { request in
      try await http.send(request)
    }
    let cache = DriveIndexCache(directory: dir, pollInterval: DriveConstants.pollInterval)
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    let first = try await cache.fetch(client: client, force: false, now: now)
    let second = try await cache.fetch(
      client: client,
      force: false,
      now: now.addingTimeInterval(60)
    )
    #expect(first == second)
    #expect(http.requests.count == 1)

    let third = try await cache.fetch(
      client: client,
      force: false,
      now: now.addingTimeInterval(DriveConstants.pollInterval)
    )
    #expect(third.items.isEmpty)
    #expect(http.requests.count == 2)
    #expect(http.requests[1].value(forHTTPHeaderField: "If-None-Match") == "\"drv1-a\"")
  }

  @Test func syncNowRefetchesAFreshCache() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let http = ScriptedDriveHTTP(steps: [
      (200, ["ETag": "\"drv1-a\""], emptyIndex),
      (200, ["ETag": "\"drv1-b\""], emptyIndex),
    ])
    let client = DriveClient(
      baseURL: URL(string: "https://invoicey.app")!,
      token: "device"
    ) { request in
      try await http.send(request)
    }
    let cache = DriveIndexCache(directory: dir, pollInterval: DriveConstants.pollInterval)
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    _ = try await cache.fetch(client: client, force: false, now: now)
    _ = try await cache.fetch(client: client, force: true, now: now.addingTimeInterval(1))
    #expect(http.requests.count == 2)
    #expect(http.requests[1].value(forHTTPHeaderField: "If-None-Match") == "\"drv1-a\"")
  }

  @Test func cacheFromAnOlderAppIsNotRevalidated() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let legacy = #"{"etag":"\"drv1-old\"","index":{"generatedAt":"2026-09-28T09:00:00Z","items":[]},"fetchedAt":"2026-09-28T09:00:00Z"}"#
    try Data(legacy.utf8).write(to: dir.appendingPathComponent("index-cache.json"))
    let http = ScriptedDriveHTTP(steps: [(200, ["ETag": "\"drv1-new\""], emptyIndex)])
    let client = DriveClient(
      baseURL: URL(string: "https://invoicey.app")!,
      token: "device"
    ) { request in
      try await http.send(request)
    }
    let cache = DriveIndexCache(directory: dir, pollInterval: DriveConstants.pollInterval)
    _ = try await cache.fetch(client: client, force: true, now: Date(timeIntervalSince1970: 1_700_000_000))
    #expect(http.requests.first?.value(forHTTPHeaderField: "If-None-Match") == nil)
  }
}
