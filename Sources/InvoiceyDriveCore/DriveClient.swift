import Foundation

public typealias DriveHTTPSend = @Sendable (URLRequest) async throws -> (Data, URLResponse)

public enum DriveIndexResult: Sendable, Equatable {
  case notModified(etag: String)
  case fetched(DriveIndex, etag: String)
}

public struct DriveClient: Sendable {
  public var baseURL: URL
  public var token: String?
  var httpSend: DriveHTTPSend

  public init(baseURL: URL, token: String? = nil, httpSend: DriveHTTPSend? = nil) {
    self.baseURL = Self.stripTrailingSlash(baseURL)
    self.token = token
    self.httpSend = httpSend ?? Self.liveHTTP
  }

  private static let liveHTTP: DriveHTTPSend = { request in
    try await URLSession.shared.data(for: request)
  }

  public func exchanging(code: String, verifier: String, redirectURI: URL) async throws
    -> TokenResponse
  {
    let url = try makeURL(path: "/api/drive/token")
    let body = TokenRequest(code: code, verifier: verifier, redirectUri: redirectURI.absoluteString)
    let data = try JSONEncoder().encode(body)
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = data
    let payload = try await send(request)
    do {
      return try DriveJSON.decoder().decode(TokenResponse.self, from: payload)
    } catch {
      throw DriveError.decodingFailed(error.localizedDescription)
    }
  }

  public func fetchLatestRelease() async throws -> DriveLatestRelease {
    let url = try makeURL(path: "/api/drive/latest")
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    let data = try await send(request)
    return try DriveLatestRelease.parse(data)
  }

  public func fetchIndex(ifNoneMatch: String? = nil) async throws -> DriveIndexResult {
    var request = try authorizedRequest(path: "/api/drive/index")
    if let ifNoneMatch, !ifNoneMatch.isEmpty {
      request.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match")
    }
    let (data, http) = try await perform(request)
    if http.statusCode == 304 {
      let etag = http.value(forHTTPHeaderField: "ETag") ?? ifNoneMatch ?? ""
      return .notModified(etag: etag)
    }
    try rejectFailure(http, data: data, request: request)
    do {
      let index = try DriveJSON.decoder().decode(DriveIndex.self, from: data)
      let etag = http.value(forHTTPHeaderField: "ETag") ?? ""
      return .fetched(index, etag: etag)
    } catch {
      throw DriveError.decodingFailed(error.localizedDescription)
    }
  }

  public func pdf(invoiceId: String) async throws -> Data {
    try await authorizedGET(path: "/api/drive/invoices/\(invoiceId)/pdf")
  }

  public func isdoc(invoiceId: String) async throws -> Data {
    try await authorizedGET(path: "/api/drive/invoices/\(invoiceId)/isdoc")
  }

  public func revoke() async throws {
    let url = try makeURL(path: "/api/drive/revoke")
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    try applyAuthorization(&request)
    _ = try await send(request)
  }

  public func connectURL(challenge: String, redirect: URL, device: String?) throws -> URL {
    guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
      throw DriveError.invalidAPIURL
    }
    components.path = "/drive/connect"
    var items = [
      URLQueryItem(name: "challenge", value: challenge),
      URLQueryItem(name: "redirect", value: redirect.absoluteString),
    ]
    if let device, !device.isEmpty {
      items.append(URLQueryItem(name: "device", value: device))
    }
    components.queryItems = items
    guard let url = components.url else {
      throw DriveError.invalidAPIURL
    }
    return url
  }

  func authorizedRequest(path: String) throws -> URLRequest {
    let url = try makeURL(path: path)
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.cachePolicy = .reloadIgnoringLocalCacheData
    try applyAuthorization(&request)
    return request
  }

  func authorizedGET(path: String) async throws -> Data {
    let request = try authorizedRequest(path: path)
    let (data, http) = try await perform(request)
    try rejectFailure(http, data: data, request: request)
    return data
  }

  func applyAuthorization(_ request: inout URLRequest) throws {
    guard let token, !token.isEmpty else {
      throw DriveError.notPaired
    }
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
  }

  func makeURL(path: String) throws -> URL {
    let root = Self.stripTrailingSlash(baseURL).absoluteString
    let suffix = path.hasPrefix("/") ? path : "/" + path
    guard let url = URL(string: root + suffix) else {
      throw DriveError.invalidAPIURL
    }
    return url
  }

  func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let (data, response) = try await httpSend(request)
    guard let http = response as? HTTPURLResponse else {
      throw DriveError.httpStatus(-1, "No HTTP response")
    }
    return (data, http)
  }

  func rejectFailure(_ http: HTTPURLResponse, data: Data, request: URLRequest) throws {
    if http.statusCode == 401 {
      throw DriveError.unauthorized
    }
    if http.statusCode == 404 {
      if request.url?.path.hasSuffix("/isdoc") == true {
        throw DriveError.isdocUnavailable
      }
      let body = String(data: data, encoding: .utf8) ?? ""
      throw DriveError.httpStatus(404, String(body.prefix(400)))
    }
    if !(200..<300).contains(http.statusCode) {
      let body = String(data: data, encoding: .utf8) ?? ""
      throw DriveError.httpStatus(http.statusCode, String(body.prefix(400)))
    }
  }

  func send(_ request: URLRequest) async throws -> Data {
    let (data, http) = try await perform(request)
    try rejectFailure(http, data: data, request: request)
    return data
  }

  static func stripTrailingSlash(_ url: URL) -> URL {
    var raw = url.absoluteString
    while raw.hasSuffix("/") {
      raw.removeLast()
    }
    return URL(string: raw) ?? url
  }
}

private struct TokenRequest: Encodable {
  var code: String
  var verifier: String
  var redirectUri: String
}
