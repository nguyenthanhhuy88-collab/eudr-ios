import Foundation

/// Client for https://eudr.lamdong.gov.vn (Laravel session-cookie API).
/// See API.md at the repo root for the endpoint map this implements.
final class APIClient {
    static let shared = APIClient()

    let baseURL = URL(string: "https://eudr.lamdong.gov.vn")!
    private let session: URLSession
    private(set) var csrfToken: String?

    /// Called when the session is irrecoverably expired (no stored credentials
    /// or silent re-login failed). SessionStore hooks this to show Login.
    var onSessionExpired: (() -> Void)?

    private init() {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.httpCookieAcceptPolicy = .always
        // Field use on weak 5G: fail in reasonable time instead of hanging
        // on a spinner; never wait indefinitely for connectivity to return.
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 90
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    // MARK: - Errors

    enum APIError: LocalizedError {
        case server(message: String, fieldErrors: [String: [String]])
        case http(status: Int)
        case sessionExpired
        case decoding(String)
        case network(Error)

        var errorDescription: String? {
            switch self {
            case .server(let message, let fieldErrors):
                let fields = fieldErrors.values.flatMap { $0 }
                if fields.isEmpty { return message }
                return ([message] + fields).filter { !$0.isEmpty }.joined(separator: "\n")
            case .http(let status):
                return "Máy chủ trả lỗi HTTP \(status)."
            case .sessionExpired:
                return "Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại."
            case .decoding(let detail):
                // Keep the underlying detail so a screenshot is diagnosable.
                let short = detail.count > 160 ? String(detail.prefix(160)) + "…" : detail
                return "Không đọc được dữ liệu từ máy chủ. (\(short))"
            case .network(let error):
                return Self.networkMessage(error)
            }
        }

        /// Server rate limit — bulk sync backs off and retries the same page.
        var isRateLimited: Bool {
            if case .http(429) = self { return true }
            return false
        }

        /// Transient connection problem worth retrying (weak field signal).
        var isTransientNetwork: Bool {
            guard case .network(let error) = self,
                  let urlError = error as? URLError else { return false }
            switch urlError.code {
            case .timedOut, .networkConnectionLost, .notConnectedToInternet,
                 .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                 .dataNotAllowed, .internationalRoamingOff:
                return true
            default:
                return false
            }
        }

        /// Vietnamese, field-friendly connection error (URLError's own
        /// localizedDescription is English on many devices).
        static func networkMessage(_ error: Error) -> String {
            guard let urlError = error as? URLError else {
                return "Lỗi kết nối: \(error.localizedDescription)"
            }
            switch urlError.code {
            case .notConnectedToInternet, .dataNotAllowed:
                return "Không có kết nối mạng. Kiểm tra sóng/4G-5G rồi thử lại; dữ liệu đã đồng bộ trên máy vẫn dùng được."
            case .timedOut:
                return "Kết nối quá chậm, máy chủ không phản hồi kịp. Thử lại khi sóng tốt hơn."
            case .networkConnectionLost:
                return "Mất kết nối giữa chừng. Thử lại giúp mình."
            case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                return "Không kết nối được tới máy chủ hệ thống. Kiểm tra mạng rồi thử lại."
            default:
                return "Lỗi kết nối: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Login / logout

    /// Mapped login flow: GET /sign-in for CSRF + cookie, then POST /login
    /// as multipart FormData {_token, email, password, remember}.
    /// Success responses observed: body `true`, a JSON redirect-URL string,
    /// or an HTTP redirect into /admin. Errors: JSON {message}.
    func login(email: String, password: String) async throws {
        let signInHTML = try await fetchHTML(path: "/sign-in")
        guard let token = Self.parseCSRFToken(fromHTML: signInHTML) else {
            throw APIError.server(message: "Không lấy được mã CSRF từ trang đăng nhập.", fieldErrors: [:])
        }
        csrfToken = token

        // NOTE: if the sign-in page ever gains a #rsa_public_key element, the web
        // client RSA-encrypts the password (JSEncrypt, PKCS#1 v1.5). It was absent
        // when mapped (2026-12-20), so the password is sent as-is over HTTPS.
        // Mirror the web client exactly (fetch.js http.post with FormData):
        // _token field appended (form already carries one, so it appears
        // twice), X-CSRF-Token header, remember checkbox value "on".
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }
        field("_token", token)
        field("email", email)
        field("password", password)
        field("remember", "on")
        field("_token", token)
        body.append(Data("--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: baseURL.appendingPathComponent("login"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue(token, forHTTPHeaderField: "X-CSRF-Token")
        request.httpBody = body

        let (data, response) = try await perform(request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        let finalPath = http?.url?.path ?? ""
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // Hard failure with a server message (422 validation, 419 CSRF, ...).
        if status >= 400, let message = Self.serverMessage(from: data) {
            throw APIError.server(message: message, fieldErrors: Self.fieldErrors(from: data))
        }

        // The success body shape varies (true / redirect string / JSON object /
        // redirect into /admin), so verify the session directly instead of
        // trusting the body: a logged-in session can open the dashboard.
        if await verifySession() {
            try await refreshCSRFToken()
            return
        }

        if let message = Self.serverMessage(from: data) {
            throw APIError.server(message: message, fieldErrors: Self.fieldErrors(from: data))
        }
        // Debug detail so a failure screenshot shows what the server said.
        let snippet = String(text.prefix(160))
        throw APIError.server(
            message: "Đăng nhập không thành công. Kiểm tra lại email/mật khẩu.\n(HTTP \(status), \(finalPath): \(snippet))",
            fieldErrors: [:]
        )
    }

    /// True when the current cookies open an authenticated page.
    private func verifySession() async -> Bool {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/dashboard"))
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await perform(request),
              let http = response as? HTTPURLResponse else { return false }
        let path = http.url?.path ?? ""
        guard path.hasPrefix("/admin") else { return false }
        let html = String(data: data, encoding: .utf8) ?? ""
        return !html.contains("name=\"password\"")
    }

    func logout() {
        csrfToken = nil
        if let cookies = HTTPCookieStorage.shared.cookies(for: baseURL) {
            for cookie in cookies {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
        Keychain.clear()
    }

    /// Whether a session cookie for the site currently exists.
    var hasSessionCookie: Bool {
        HTTPCookieStorage.shared.cookies(for: baseURL)?.isEmpty == false
    }

    /// Refresh the CSRF token from an authenticated page's meta tag.
    /// Laravel rotates the token on login, so this runs after every login
    /// and whenever a request fails with 419.
    func refreshCSRFToken() async throws {
        let html = try await fetchHTML(path: "/admin/dashboard")
        if let token = Self.parseCSRFToken(fromHTML: html) {
            csrfToken = token
        }
    }

    // MARK: - Generic requests

    /// GET a JSON endpoint and decode `data` from the {data, message} envelope.
    /// Some endpoints (provinces/list) return a bare JSON array instead.
    func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        let data = try await requestData(method: "GET", path: path, query: query, jsonBody: nil)
        return try decodeEnvelopeOrBare(data)
    }

    /// GET an endpoint whose `data` may legitimately be null/empty
    /// (e.g. find-at-point outside every lot): returns nil instead of
    /// throwing a decoding error.
    func getOptional<T: Decodable>(_ path: String,
                                   query: [String: String] = [:]) async throws -> T? {
        let data = try await requestData(method: "GET", path: path, query: query, jsonBody: nil)
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let payload = root["data"] {
            if payload is NSNull { return nil }
            if let array = payload as? [Any], array.isEmpty { return nil }
            if let dict = payload as? [String: Any], dict.isEmpty { return nil }
        }
        return try decodeEnvelopeOrBare(data)
    }

    /// GET raw response data (e.g. GeoJSON, which has no {data} envelope).
    func getRaw(_ path: String, query: [String: String] = [:]) async throws -> Data {
        try await requestData(method: "GET", path: path, query: query, jsonBody: nil)
    }

    /// GET a paginated endpoint: {data: {current_page, data: [...], ...}}.
    func getPage<T: Decodable>(_ path: String, query: [String: String]) async throws -> Paginator<T> {
        let data = try await requestData(method: "GET", path: path, query: query, jsonBody: nil)
        do {
            let envelope = try JSONDecoder().decode(Envelope<Paginator<T>>.self, from: data)
            guard let page = envelope.data else { throw APIError.decoding("missing paginator") }
            return page
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.decoding(String(describing: error))
        }
    }

    /// One page of a paginated endpoint as raw per-item JSON (offline sync
    /// stores the raw item next to denormalized columns).
    struct RawPage {
        var items: [Data]
        var currentPage: Int
        var lastPage: Int
        var total: Int
    }

    func getRawPage(_ path: String, query: [String: String]) async throws -> RawPage {
        let data = try await requestData(method: "GET", path: path, query: query, jsonBody: nil)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let paginator = root["data"] as? [String: Any],
              let items = paginator["data"] as? [[String: Any]] else {
            throw APIError.decoding("unexpected paginator shape")
        }
        func intValue(_ key: String, fallback: Int) -> Int {
            if let n = paginator[key] as? NSNumber { return n.intValue }
            if let s = paginator[key] as? String, let n = Int(s) { return n }
            return fallback
        }
        return RawPage(
            items: items.map { (try? JSONSerialization.data(withJSONObject: $0)) ?? Data() },
            currentPage: intValue("current_page", fallback: 1),
            lastPage: intValue("last_page", fallback: 1),
            total: intValue("total", fallback: items.count)
        )
    }

    /// POST/PATCH/DELETE with a JSON body. PATCH and DELETE are sent as POST
    /// with the Laravel `_method` override, matching the web http wrapper.
    /// `_token` is injected automatically. Returns decoded `data` if present.
    @discardableResult
    func send<T: Decodable>(method: String, path: String, query: [String: String] = [:],
                            body: [String: Any] = [:]) async throws -> T {
        let data = try await requestData(method: method, path: path, query: query, jsonBody: body)
        return try decodeEnvelopeOrBare(data)
    }

    /// Same as send(), for endpoints whose response body we don't need.
    @discardableResult
    func sendIgnoringData(method: String, path: String, query: [String: String] = [:],
                          body: [String: Any] = [:]) async throws -> String? {
        let data = try await requestData(method: method, path: path, query: query, jsonBody: body)
        return Self.serverMessage(from: data)
    }

    // MARK: - Core plumbing

    private func requestData(method: String, path: String, query: [String: String],
                             jsonBody: [String: Any]?, allowRetry: Bool = true) async throws -> Data {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query
                .sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")

        if method == "GET" {
            request.httpMethod = "GET"
        } else {
            request.httpMethod = "POST"
            var payload = jsonBody ?? [:]
            if method != "POST" { payload["_method"] = method }
            if let csrfToken { payload["_token"] = csrfToken }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let csrfToken { request.setValue(csrfToken, forHTTPHeaderField: "X-CSRF-TOKEN") }
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        }

        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.decoding("no http response")
        }
        let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
        let looksLikeHTML = contentType.contains("text/html")
        let finalPath = http.url?.path ?? ""

        // Session expired: bounced to the login page, or 401/419.
        let sessionGone = http.statusCode == 401 || http.statusCode == 419
            || finalPath == "/sign-in" || finalPath == "/login"
            || (looksLikeHTML && method == "GET" && path.hasPrefix("/api"))
        if sessionGone {
            if allowRetry, await silentRelogin() {
                return try await requestData(method: method, path: path, query: query,
                                             jsonBody: jsonBody, allowRetry: false)
            }
            onSessionExpired?()
            throw APIError.sessionExpired
        }

        if !(200..<300).contains(http.statusCode) {
            // Keep 429 as a status (not a server message) so bulk sync can
            // detect rate limiting and back off.
            if http.statusCode == 429 { throw APIError.http(status: 429) }
            if let message = Self.serverMessage(from: data) {
                throw APIError.server(message: message, fieldErrors: Self.fieldErrors(from: data))
            }
            throw APIError.http(status: http.statusCode)
        }
        return data
    }

    /// In-flight silent re-login, shared so parallel requests that all hit
    /// an expired session trigger ONE login instead of racing each other
    /// (racing logins can invalidate each other's cookies/CSRF).
    private var reloginTask: (id: UUID, task: Task<Bool, Never>)?
    private let reloginLock = NSLock()

    private func silentRelogin() async -> Bool {
        let entry: (id: UUID, task: Task<Bool, Never>) = reloginLock.withLock {
            if let existing = reloginTask { return existing }
            let created = Task<Bool, Never> { [weak self] in
                guard let self, let creds = Keychain.load() else { return false }
                do {
                    try await self.login(email: creds.email, password: creds.password)
                    return true
                } catch {
                    return false
                }
            }
            let entry = (id: UUID(), task: created)
            reloginTask = entry
            return entry
        }
        let result = await entry.task.value
        reloginLock.withLock {
            if reloginTask?.id == entry.id { reloginTask = nil }
        }
        return result
    }

    private func fetchHTML(path: String) async throws -> String {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let (data, _) = try await perform(request)
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            // View disappeared / sync cancelled: not a user-facing error.
            throw CancellationError()
        } catch {
            throw APIError.network(error)
        }
    }

    private func decodeEnvelopeOrBare<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(Envelope<T>.self, from: data), let value = envelope.data {
            return value
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            if let message = Self.serverMessage(from: data) {
                throw APIError.server(message: message, fieldErrors: Self.fieldErrors(from: data))
            }
            throw APIError.decoding(String(describing: error))
        }
    }

    // MARK: - Parsing helpers

    static func parseCSRFToken(fromHTML html: String) -> String? {
        // <meta name="csrf_token" content="..."> or <meta name="csrf-token" ...>,
        // attribute order varies; also hidden <input name="_token" value="...">.
        let patterns = [
            #"<meta[^>]*name=["']csrf[_-]token["'][^>]*content=["']([^"']+)["']"#,
            #"<meta[^>]*content=["']([^"']+)["'][^>]*name=["']csrf[_-]token["']"#,
            #"<input[^>]*name=["']_token["'][^>]*value=["']([^"']+)["']"#,
            #"<input[^>]*value=["']([^"']+)["'][^>]*name=["']_token["']"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               match.numberOfRanges > 1,
               let range = Range(match.range(at: 1), in: html) {
                return String(html[range])
            }
        }
        return nil
    }

    static func serverMessage(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj["message"] as? String
    }

    static func fieldErrors(from data: Data) -> [String: [String]] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let errors = obj["errors"] as? [String: Any] else { return [:] }
        var result: [String: [String]] = [:]
        for (key, value) in errors {
            if let list = value as? [String] { result[key] = list }
            else if let single = value as? String { result[key] = [single] }
        }
        return result
    }
}
