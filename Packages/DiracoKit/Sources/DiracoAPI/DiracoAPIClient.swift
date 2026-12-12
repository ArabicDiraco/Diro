@_exported import DiracoCore
import Foundation

/// Client for the DIRACO API (`DIRACO-api`, ASP.NET Core, routes under `/api/v1`).
///
/// Only public endpoints and endpoints a signed-in person may call belong in an app.
/// Never put an API key (`w1_live_...`) in the app: native apps sign people in with
/// OAuth 2.0 + PKCE (`DiracoOAuth`) and send the access token instead.
public final class DiracoAPIClient: @unchecked Sendable {
    public struct Configuration: Sendable {
        /// Public address of the API, for example `https://api.diraco.com`.
        public var baseURL: URL
        /// Returns the current OAuth access token, or nil for anonymous calls.
        public var accessToken: @Sendable () async -> String?

        public init(baseURL: URL, accessToken: @escaping @Sendable () async -> String? = { nil }) {
            self.baseURL = baseURL
            self.accessToken = accessToken
        }
    }

    public let configuration: Configuration
    private let http: HTTPClient

    public init(configuration: Configuration, http: HTTPClient = HTTPClient()) {
        self.configuration = configuration
        self.http = http
    }

    public convenience init(baseURL: URL) {
        self.init(configuration: Configuration(baseURL: baseURL))
    }

    // MARK: Status

    /// `GET /api/v1/status`
    public func status() async throws -> APIStatus {
        try await get("api/v1/status")
    }

    /// `GET /health` (plain text, for example `Healthy`).
    public func health() async throws -> String {
        let req = try await request("health")
        let data = try await http.data(for: req)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: News

    /// `GET /api/v1/news`: published articles, newest first.
    public func news(page: Int = 1, pageSize: Int = 20, tag: String? = nil, search: String? = nil) async throws -> PagedList<Article> {
        var query = [URLQueryItem(name: "page", value: String(page)), URLQueryItem(name: "pageSize", value: String(pageSize))]
        if let tag { query.append(URLQueryItem(name: "tag", value: tag)) }
        if let search { query.append(URLQueryItem(name: "searchQuery", value: search)) }
        return try await get("api/v1/news", query: query)
    }

    /// `GET /api/v1/news/breaking`
    public func breakingNews(limit: Int = 10) async throws -> [Article] {
        try await get("api/v1/news/breaking", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    /// `GET /api/v1/news/featured`
    public func featuredNews() async throws -> [Article] {
        try await get("api/v1/news/featured")
    }

    /// `GET /api/v1/news/{slug}`: one article by slug or id.
    public func article(_ slugOrId: String) async throws -> Article {
        guard let escaped = slugOrId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))),
              !escaped.isEmpty else {
            throw DiracoError.invalidInput("article slug")
        }
        return try await get("api/v1/news/\(escaped)")
    }

    // MARK: Generic

    /// `GET` any path under the base URL and decode the JSON answer.
    public func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try await http.json(T.self, for: try await request(path, query: query))
    }

    /// Sends a JSON body with any method and decodes the JSON answer.
    public func send<Body: Encodable, T: Decodable>(_ method: String, _ path: String, body: Body) async throws -> T {
        var req = try await request(path)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        return try await http.json(T.self, for: req)
    }

    private func request(_ path: String, query: [URLQueryItem] = []) async throws -> URLRequest {
        guard var components = URLComponents(url: configuration.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw DiracoError.invalidInput("path \(path)")
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw DiracoError.invalidInput("path \(path)") }
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = await configuration.accessToken() {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return req
    }
}
