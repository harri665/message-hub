import Foundation

struct HubError: LocalizedError, Sendable {
    var status: Int
    var message: String
    var errorDescription: String? { message }
}

/// Plain HTTP to the hub: the session cookie is sent by hand (as the desktop app does), so nothing depends on a shared
/// cookie store, and the session token lives in the Keychain.
final class HubClient: @unchecked Sendable {
    let server: String
    var token: String?
    /// Called on any 401 while signed in: the session ended on the hub.
    var onUnauthorized: (@Sendable () -> Void)?

    let session: URLSession

    init(server: String, token: String?, protocolClasses: [AnyClass] = []) {
        self.server = server
        self.token = token
        let cfg = URLSessionConfiguration.default
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.timeoutIntervalForRequest = 60
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.waitsForConnectivity = false
        if !protocolClasses.isEmpty { cfg.protocolClasses = protocolClasses + (cfg.protocolClasses ?? []) }
        session = URLSession(configuration: cfg)
    }

    /// "messages.example.com" -> "https://messages.example.com", trailing slashes dropped. Nil when it isn't an address.
    static func normalize(_ input: String) -> String? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.isEmpty { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard let u = URL(string: s), let host = u.host, !host.isEmpty else { return nil }
        return s
    }

    func url(_ path: String) -> URL { URL(string: server + path)! }

    func request(_ path: String, method: String = "GET", body: Data? = nil, contentType: String? = "application/json") -> URLRequest {
        var r = URLRequest(url: url(path))
        r.httpMethod = method
        if let token, !token.isEmpty { r.setValue("mh_session=" + token, forHTTPHeaderField: "Cookie") }
        r.setValue("MessageHubiOS/1.0", forHTTPHeaderField: "User-Agent")
        if method != "GET" {
            if let contentType { r.setValue(contentType, forHTTPHeaderField: "Content-Type") }
            r.httpBody = body ?? Data("{}".utf8)
        }
        return r
    }

    private func check(_ data: Data, _ response: URLResponse) throws -> Data {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) { return data }
        if status == 401, token != nil { onUnauthorized?() }
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let msg = (obj?["error"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "The hub answered \(status)"
        throw HubError(status: status, message: msg)
    }

    private func wrap(_ error: Error) -> Error {
        if error is HubError { return error }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorTimedOut { return HubError(status: 0, message: "The hub did not answer in time") }
        return HubError(status: 0, message: ns.localizedDescription)
    }

    func data(_ r: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: r)
            return try check(data, response)
        } catch { throw wrap(error) }
    }

    func get<T: Decodable>(_ path: String, as: T.Type = T.self) async throws -> T {
        let d = try await data(request(path))
        do { return try JSONCoding.decoder.decode(T.self, from: d) }
        catch { throw HubError(status: 0, message: "The hub sent something this app can't read (\(path))") }
    }

    /// POST/PATCH/DELETE with a JSON object body. `NSNull()` values are sent as null.
    @discardableResult
    func send(_ method: String, _ path: String, _ body: [String: Any] = [:]) async throws -> Data {
        let json = try JSONSerialization.data(withJSONObject: body)
        return try await data(request(path, method: method, body: json))
    }

    func send<T: Decodable>(_ method: String, _ path: String, _ body: [String: Any] = [:], as: T.Type) async throws -> T {
        let d = try await send(method, path, body)
        return try JSONCoding.decoder.decode(T.self, from: d)
    }

    /// POST /api/auth/login; returns the session cookie's value.
    func login(password: String) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["password": password])
        let r = request("/api/auth/login", method: "POST", body: body)
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(for: r) }
        catch {
            let host = URL(string: server)?.host ?? server
            throw HubError(status: 0, message: "Could not reach \(host). \((error as NSError).localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else { throw HubError(status: 0, message: "No answer from the hub") }
        if http.statusCode != 200 {
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            throw HubError(status: http.statusCode, message: (obj?["error"] as? String) ?? "Sign-in failed (the hub answered \(http.statusCode))")
        }
        let headers = http.allHeaderFields.reduce(into: [String: String]()) { acc, kv in
            if let k = kv.key as? String, let v = kv.value as? String { acc[k] = v }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: http.url ?? url("/"))
        if let c = cookies.first(where: { $0.name == "mh_session" }) { return c.value }
        // Some proxies fold Set-Cookie headers; fall back to reading the raw header.
        if let raw = http.value(forHTTPHeaderField: "Set-Cookie"), let r = raw.range(of: "mh_session=") {
            let rest = raw[r.upperBound...]
            return String(rest.prefix { $0 != ";" && $0 != "," })
        }
        throw HubError(status: 0, message: "The hub did not start a session")
    }

    /// Downloads to a temporary file (large videos never sit in memory).
    func download(_ path: String) async throws -> URL {
        do {
            let (tmp, response) = try await session.download(for: request(path))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(status) { return tmp }
            let data = (try? Data(contentsOf: tmp)) ?? Data()
            try? FileManager.default.removeItem(at: tmp)
            if status == 401, token != nil { onUnauthorized?() }
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            throw HubError(status: status, message: (obj?["error"] as? String) ?? "Not available (\(status))")
        } catch { throw wrap(error) }
    }

    /// POST /api/threads/:tid/send-file as multipart: the fields first (the hub reads them before the file), then the file.
    func upload(tid: String, file: URL, filename: String, mime: String, conversationId: Int64?, caption: String?, voice: Bool) async throws {
        let boundary = "mh-" + UUID().uuidString
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        if let conversationId, conversationId > 0 { field("conversationId", String(conversationId)) }
        if let caption, !caption.isEmpty { field("caption", caption) }
        if voice { field("voice", "true") }
        let safeName = filename.replacingOccurrences(of: "\"", with: "_")
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8))
        body.append(try Data(contentsOf: file))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var r = request("/api/threads/\(tid)/send-file", method: "POST", body: nil, contentType: "multipart/form-data; boundary=\(boundary)")
        r.httpBody = nil  // upload(for:from:) sends `body`
        do {
            let (data, response) = try await session.upload(for: r, from: body)
            _ = try check(data, response)
        } catch { throw wrap(error) }
    }

    /// The live feed's address and headers: the hub only lets its own pages open it (it checks Origin against its host).
    func liveRequest() -> URLRequest? {
        guard var comps = URLComponents(string: server + "/api/live"), let base = URL(string: server) else { return nil }
        comps.scheme = base.scheme == "https" ? "wss" : "ws"
        guard let u = comps.url else { return nil }
        var r = URLRequest(url: u)
        if let token { r.setValue("mh_session=" + token, forHTTPHeaderField: "Cookie") }
        let port = base.port.map { ":\($0)" } ?? ""
        r.setValue("\(base.scheme ?? "https")://\(base.host ?? "")\(port)", forHTTPHeaderField: "Origin")
        r.setValue("MessageHubiOS/1.0", forHTTPHeaderField: "User-Agent")
        return r
    }
}

extension String {
    /// Percent-encoded for a query value.
    var queryEscaped: String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
}
