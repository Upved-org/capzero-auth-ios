import AppAuthCore
import AuthenticationServices
import SwiftUI

private final class Network: NSObject, URLSessionTaskDelegate {
  // Never forward a bearer credential or a revocation request through a redirect.
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
@MainActor
final class Account: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
  @Published var busy = false
  @Published var message = ""
  private var browser: ASWebAuthenticationSession?
  private let issuer: URL, client: String, resource: URL
  private let network = URLSession(
    configuration: .ephemeral, delegate: Network(), delegateQueue: nil)
  private var callback: URL { issuer.appending(path: "app/callback") }
  private var store: CredentialStore {
    CredentialStore(
      environment: [issuer.absoluteString, client, resource.absoluteString].joined(separator: "|"))
  }
  override init() {
    let bundle = Bundle.main
    func value(_ key: String) -> String {
      bundle.object(forInfoDictionaryKey: key) as? String ?? ""
    }
    issuer = URL(string: "https://" + value("AuthHost"))!
    client = value("AuthClient")
    resource = URL(string: "https://" + value("ResourceHost") + value("ResourcePath"))!
    super.init()
  }
  func run(_ operation: @escaping () async throws -> String) {
    guard !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      do { message = try await operation() } catch {
        message = "Request did not complete. Check your connection and access, then try again."
      }
    }
  }
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
      ?? UIWindow()
  }
  private func open(_ url: URL) async throws -> URL {
    try await withCheckedThrowingContinuation { continuation in
      let session = ASWebAuthenticationSession(
        url: url, callback: .https(host: issuer.host!, path: callback.path)
      ) { url, _ in
        if let url {
          continuation.resume(returning: url)
        } else {
          continuation.resume(throwing: AccessFailure.refused)
        }
      }
      session.presentationContextProvider = self
      browser = session
      if !session.start() { continuation.resume(throwing: AccessFailure.refused) }
    }
  }
  private func discover() async throws -> OIDServiceConfiguration {
    let config: OIDServiceConfiguration = try await withCheckedThrowingContinuation {
      continuation in
      OIDAuthorizationService.discoverConfiguration(forIssuer: issuer) { config, _ in
        if let config {
          continuation.resume(returning: config)
        } else {
          continuation.resume(throwing: AccessFailure.refused)
        }
      }
    }
    guard config.discoveryDocument?.issuer == issuer,
      [config.authorizationEndpoint, config.tokenEndpoint, config.endSessionEndpoint].allSatisfy({
        url in
        url?.scheme == "https" && url?.host == issuer.host && url?.port == issuer.port
      })
    else { throw AccessFailure.refused }
    return config
  }
  private func exchange(_ request: OIDTokenRequest, original: OIDAuthorizationResponse?)
    async throws -> OIDTokenResponse
  {
    try await withCheckedThrowingContinuation { continuation in
      OIDAuthorizationService.perform(request, originalAuthorizationResponse: original) {
        tokens, _ in
        if let tokens {
          continuation.resume(returning: tokens)
        } else {
          continuation.resume(throwing: AccessFailure.refused)
        }
      }
    }
  }
  func signIn() async throws -> String {
    if let saved = try store.read() {
      guard !saved.revoking else { throw AccessFailure.refused }
      return try await callAPI()
    }
    let config = try await discover()
    let request = OIDAuthorizationRequest(
      configuration: config, clientId: client, scopes: ["openid", "email", "offline_access"],
      redirectURL: callback, responseType: "code", nonce: UUID().uuidString,
      additionalParameters: ["resource": resource.absoluteString])
    let returned = try await open(request.authorizationRequestURL())
    let items = URLComponents(url: returned, resolvingAgainstBaseURL: false)?.queryItems ?? []
    var parameters: [String: String] = [:]
    for item in items {
      guard parameters[item.name] == nil, let value = item.value else {
        throw AccessFailure.refused
      }
      parameters[item.name] = value
    }
    guard parameters["error"] == nil, parameters["code"] != nil,
      parameters["state"] == request.state
    else { throw AccessFailure.refused }
    let response = OIDAuthorizationResponse(
      request: request, parameters: parameters as [String: NSString])
    guard
      let tokenRequest = response.tokenExchangeRequest(withAdditionalParameters: [
        "resource": resource.absoluteString
      ])
    else { throw AccessFailure.refused }
    let tokens = try await exchange(tokenRequest, original: response)
    guard let access = tokens.accessToken, let refresh = tokens.refreshToken,
      let hint = tokens.idToken,
      let subject = OIDIDToken(idTokenString: hint)?.subject
    else { throw AccessFailure.refused }
    try store.write(Grant(access: access, refresh: refresh, hint: hint, subject: subject))
    return try await callAPI()
  }
  func callAPI() async throws -> String {
    guard let session = try store.read(), !session.revoking else { throw AccessFailure.refused }
    var request = URLRequest(url: resource)
    request.setValue("Bearer " + session.access, forHTTPHeaderField: "Authorization")
    let (data, response) = try await network.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200,
      let subject = try JSONDecoder().decode([String: String].self, from: data)["subject"],
      subject == session.subject
    else { throw AccessFailure.refused }
    return "Signed in as " + subject
  }
  func refresh() async throws -> String {
    guard let session = try store.read(), !session.revoking else { throw AccessFailure.refused }
    let request = OIDTokenRequest(
      configuration: try await discover(), grantType: "refresh_token", authorizationCode: nil,
      redirectURL: nil, clientID: client, clientSecret: nil, scopes: nil,
      refreshToken: session.refresh, codeVerifier: nil,
      additionalParameters: ["resource": resource.absoluteString])
    let tokens = try await exchange(request, original: nil)
    guard let access = tokens.accessToken, let refresh = tokens.refreshToken else {
      throw AccessFailure.refused
    }
    let hint = tokens.idToken ?? session.hint
    guard OIDIDToken(idTokenString: hint)?.subject == session.subject else {
      throw AccessFailure.refused
    }
    try store.write(Grant(access: access, refresh: refresh, hint: hint, subject: session.subject))
    return try await callAPI()
  }
  func signOut() async throws -> String {
    guard var session = try store.read() else { return "Signed out." }
    session.revoking = true
    try store.write(session)
    let config = try await discover()
    guard
      let urlString = config.discoveryDocument?.discoveryDictionary["revocation_endpoint"]
        as? String,
      let url = URL(string: urlString), url.scheme == "https", url.host == issuer.host,
      url.port == issuer.port,
      let end = config.endSessionEndpoint
    else { throw AccessFailure.refused }
    var fields = URLComponents()
    fields.queryItems = [
      "token": session.refresh, "token_type_hint": "refresh_token", "client_id": client,
    ].map { URLQueryItem(name: $0.key, value: $0.value) }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = fields.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(
      using: .utf8)
    let (_, response) = try await network.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw AccessFailure.refused }
    var logout = URLComponents(url: end, resolvingAgainstBaseURL: false)!
    logout.queryItems = [
      URLQueryItem(name: "id_token_hint", value: session.hint),
      URLQueryItem(name: "post_logout_redirect_uri", value: callback.absoluteString),
    ]
    _ = try await open(logout.url!)
    try store.clear()
    return "Signed out."
  }
}
