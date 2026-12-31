import Foundation
import Testing
import WebKit

@testable import Hana

/// Cookie helpers shared by the session and Cloudflare suites.
protocol CookieTestHelpers {}

extension CookieTestHelpers {
  func makeCookie(
    domain: String,
    name: String,
    value: String = "value",
    expires: Date? = nil
  ) throws -> HTTPCookie {
    var properties: [HTTPCookiePropertyKey: Any] = [
      .domain: domain,
      .path: "/",
      .name: name,
      .value: value,
      .secure: "TRUE",
    ]
    if let expires {
      properties[.expires] = expires
    }
    return try #require(HTTPCookie(properties: properties))
  }

  func set(_ cookie: HTTPCookie, in store: WKHTTPCookieStore) async {
    await withCheckedContinuation { continuation in
      store.setCookie(cookie) { continuation.resume() }
    }
  }

  func remove(_ cookie: HTTPCookie, from store: WKHTTPCookieStore) async {
    await withCheckedContinuation { continuation in
      store.delete(cookie) { continuation.resume() }
    }
  }

  func allCookies(in store: WKHTTPCookieStore) async -> [HTTPCookie] {
    await withCheckedContinuation { continuation in
      store.getAllCookies { continuation.resume(returning: $0) }
    }
  }
}

@MainActor
final class ControlledInvalidationGate {
  private var continuation: CheckedContinuation<Void, Never>?
  private(set) var didStart = false

  func wait() async {
    didStart = true
    await withCheckedContinuation { continuation in
      self.continuation = continuation
    }
  }

  func resume() {
    let continuation = continuation
    self.continuation = nil
    continuation?.resume()
  }
}

@MainActor
final class ControlledCookieLoader {
  private var continuation: CheckedContinuation<[HTTPCookie], Never>?
  private(set) var didStart = false

  func load() async -> [HTTPCookie] {
    didStart = true
    return await withCheckedContinuation { continuation in
      self.continuation = continuation
    }
  }

  func resume(with cookies: [HTTPCookie]) {
    let continuation = continuation
    self.continuation = nil
    continuation?.resume(returning: cookies)
  }
}

@MainActor
final class TestCredentialStore: CredentialStore {
  enum Failure: Error {
    case forced
  }

  var values: [String: Data] = [:]
  var failReads = false
  var failWrites = false
  var failRemovals = false

  func data(for account: String) throws -> Data? {
    if failReads { throw Failure.forced }
    return values[account]
  }

  func set(_ data: Data, for account: String) throws {
    if failWrites { throw Failure.forced }
    values[account] = data
  }

  func removeData(for account: String) throws {
    if failRemovals { throw Failure.forced }
    values[account] = nil
  }
}

struct TestContext {
  let suiteName: String
  let defaults: UserDefaults

  init() throws {
    let suiteName = "SessionCookieStoreTests.\(UUID().uuidString)"
    self.suiteName = suiteName
    self.defaults = try #require(UserDefaults(suiteName: suiteName))
    self.defaults.removePersistentDomain(forName: suiteName)
  }

  func cleanup() {
    defaults.removePersistentDomain(forName: suiteName)
  }
}
