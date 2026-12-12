import Foundation

/// `ApiStatusDto`
public struct APIStatus: Decodable, Sendable, Equatable {
    public let status: String
    public let version: String
    public let timestampUtc: Date?
    public let services: [String: String]
}

/// `PagedList<T>`
public struct PagedList<Item: Decodable & Sendable>: Decodable, Sendable {
    public let items: [Item]
    public let pageNumber: Int
    public let pageSize: Int
    public let totalCount: Int
    public let totalPages: Int?
    public let hasNextPage: Bool?
}

/// `ArticleDto` (published news). Optional where older API versions may leave a field out.
public struct Article: Decodable, Sendable, Identifiable, Equatable {
    public let id: String
    public let title: String
    public let slug: String
    public let summary: String?
    public let content: String?
    public let coverImageUrl: String?
    public let audioVersionUrl: String?
    public let publisher: String?
    public let authorName: String?
    public let isBreakingNews: Bool?
    public let isFeatured: Bool?
    public let publishedAtUtc: Date?
    public let viewCount: Int64?
    public let likeCount: Int64?
    public let commentCount: Int64?
    public let categories: [Category]?
    public let tags: [String]?

    public struct Category: Decodable, Sendable, Equatable {
        public let id: String?
        public let name: String
        public let slug: String?
    }
}

/// `OAuthTokenResponse`
public struct OAuthTokens: Codable, Sendable, Equatable {
    public let accessToken: String
    public let tokenType: String
    public let expiresIn: Int
    public let refreshToken: String?
    public let scope: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case tokenType = "token_type"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
        case scope
    }
}
