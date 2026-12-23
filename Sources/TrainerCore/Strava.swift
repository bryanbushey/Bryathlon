import Foundation

/// Strava OAuth + upload requests and response parsing (no networking here, so it can be checked).
/// Docs: https://developers.strava.com/docs/authentication/ and /docs/uploads/
public enum StravaAPI {
    public static let authorizeURL = URL(string: "https://www.strava.com/oauth/authorize")!
    public static let tokenURL = URL(string: "https://www.strava.com/oauth/token")!
    public static let deauthorizeURL = URL(string: "https://www.strava.com/oauth/deauthorize")!
    public static let uploadsURL = URL(string: "https://www.strava.com/api/v3/uploads")!
    public static let settingsURL = URL(string: "https://www.strava.com/settings/api")!
    /// Uploading needs activity:write; read gives the athlete's name for the "Connected as" line.
    public static let scope = "read,activity:write"

    /// The browser page where the rider approves access. Strava redirects to `redirectURI?code=…&state=…`.
    public static func authorizeURL(clientID: String, redirectURI: String, state: String) -> URL {
        var c = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false)!
        c.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "approval_prompt", value: "auto"),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "state", value: state),
        ]
        return c.url!
    }

    /// Reads `code`, `state`, `scope` and `error` from the redirect's request line ("GET /path?query HTTP/1.1").
    public static func callbackParameters(requestLine: String) -> [String: String] {
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, let c = URLComponents(string: "http://localhost" + parts[1]) else { return [:] }
        var out: [String: String] = [:]
        for q in c.queryItems ?? [] { out[q.name] = q.value ?? "" }
        return out
    }

    public static func tokenExchange(clientID: String, secret: String, code: String) -> URLRequest {
        form(tokenURL, ["client_id": clientID, "client_secret": secret, "code": code, "grant_type": "authorization_code"])
    }

    public static func tokenRefresh(clientID: String, secret: String, refreshToken: String) -> URLRequest {
        form(tokenURL, ["client_id": clientID, "client_secret": secret, "grant_type": "refresh_token",
                        "refresh_token": refreshToken])
    }

    public static func deauthorize(accessToken: String) -> URLRequest {
        form(deauthorizeURL, ["access_token": accessToken])
    }

    /// multipart/form-data POST of a .FIT file, posted as a Virtual Ride (never an outdoor one).
    /// `trainer` is left out on purpose: Strava hides the map of a ride tagged as indoor. Files without
    /// positions are marked stationary by Strava itself. https://developers.strava.com/docs/uploads/
    public static func upload(fit: Data, fileName: String, name: String, description: String,
                              accessToken: String, boundary: String = "Bryathlon-\(UUID().uuidString)") -> URLRequest {
        var body = Data()
        func field(_ k: String, _ v: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".data(using: .utf8)!)
        }
        field("data_type", "fit")
        field("name", name)
        field("description", description)
        field("sport_type", "VirtualRide")
        field("external_id", fileName)
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(fit)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var r = URLRequest(url: uploadsURL)
        r.httpMethod = "POST"
        r.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        return r
    }

    public static func uploadStatus(id: Int, accessToken: String) -> URLRequest {
        var r = URLRequest(url: uploadsURL.appendingPathComponent(String(id)))
        r.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        return r
    }

    private static func form(_ url: URL, _ fields: [String: String]) -> URLRequest {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = body.data(using: .utf8)
        return r
    }
}

/// Token response from /oauth/token (both the first exchange and refreshes).
public struct StravaTokens: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Int          // unix seconds
    public var athleteName: String?    // only in the first exchange

    public init(accessToken: String, refreshToken: String, expiresAt: Int, athleteName: String? = nil) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.athleteName = athleteName
    }

    /// True if the access token runs out within `margin` seconds (Strava's last 6 hours).
    public func needsRefresh(now: Date = Date(), margin: TimeInterval = 300) -> Bool {
        Double(expiresAt) - now.timeIntervalSince1970 < margin
    }

    public static func parse(_ data: Data) throws -> StravaTokens {
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw StravaError.badResponse }
        if j["message"] is String, j["access_token"] == nil { throw StravaError.from(j) }
        guard let access = j["access_token"] as? String, let refresh = j["refresh_token"] as? String,
              let expires = (j["expires_at"] as? NSNumber)?.intValue else { throw StravaError.badResponse }
        var name: String?
        if let a = j["athlete"] as? [String: Any] {
            let n = [a["firstname"] as? String, a["lastname"] as? String].compactMap { $0 }.joined(separator: " ")
            name = n.isEmpty ? nil : n
        }
        return StravaTokens(accessToken: access, refreshToken: refresh, expiresAt: expires, athleteName: name)
    }
}

/// /api/v3/uploads response. Strava processes the file in the background: poll until activityID or error.
public struct StravaUploadStatus: Equatable, Sendable {
    public var id: Int
    public var activityID: Int?
    public var error: String?
    public var status: String

    public var isDone: Bool { activityID != nil || error != nil }

    public static func parse(_ data: Data) throws -> StravaUploadStatus {
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw StravaError.badResponse }
        guard let id = (j["id"] as? NSNumber)?.intValue else {
            throw StravaError.from(j)
        }
        // The error text can carry HTML (a duplicate links to the other activity).
        let err = (j["error"] as? String)?.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return StravaUploadStatus(id: id, activityID: (j["activity_id"] as? NSNumber)?.intValue,
                                  error: (err?.isEmpty ?? true) ? nil : err,
                                  status: (j["status"] as? String) ?? "")
    }

    public static func activityURL(_ id: Int) -> URL { URL(string: "https://www.strava.com/activities/\(id)")! }
}

public enum StravaError: Error, LocalizedError, Equatable {
    case badResponse
    case api(String)
    case notConnected
    /// Strava no longer accepts the saved sign-in: only connecting again helps.
    case signInExpired

    /// Reads an error body: {"message":"Bad Request","errors":[{"resource":"…","field":"…","code":"…"}]}.
    /// The message alone says nothing useful, so the details go with it.
    static func from(_ j: [String: Any]) -> StravaError {
        let errors = (j["errors"] as? [[String: Any]]) ?? []
        if errors.contains(where: { ($0["resource"] as? String) == "RefreshToken" || ($0["field"] as? String) == "refresh_token" }) {
            return .signInExpired
        }
        let details = errors.map { e in
            ["resource", "field", "code"].compactMap { e[$0] as? String }.filter { !$0.isEmpty }.joined(separator: " ")
        }.filter { !$0.isEmpty }
        let message = (j["message"] as? String) ?? "Unexpected response"
        return .api("Strava said: " + message + (details.isEmpty ? "" : " (" + details.joined(separator: "; ") + ")"))
    }

    public var errorDescription: String? {
        switch self {
        case .badResponse: return "Strava sent an unexpected response."
        case .api(let m): return m
        case .notConnected: return "Not connected to Strava."
        case .signInExpired: return "Your Strava sign-in no longer works. Connect again, then upload the ride."
        }
    }
}
