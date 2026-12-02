import Foundation

/// Pure helpers for ntfy URLs, topic names and auth headers.
enum NtfyAPI {
    /// Accepts "ntfy.sh", "https://ntfy.sh/", "http://10.0.0.5:8080" and so on.
    static func normalizedBaseURL(_ string: String) -> URL? {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        // A bare scheme such as "https://" (the starting value for a new server).
        if text.wholeMatch(of: /[A-Za-z][A-Za-z0-9+.\-]*:\/*/) != nil { return nil }
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty
        else { return nil }
        return url
    }

    /// One stream for several topics: `/<t1>,<t2>/json?since=<unix time>`.
    static func streamURL(base: URL, topics: [String], since: Int?) -> URL {
        var url = base.appending(path: topics.joined(separator: ",")).appending(path: "json")
        if let since {
            url.append(queryItems: [URLQueryItem(name: "since", value: String(since))])
        }
        return url
    }

    static func topicURL(base: URL, topic: String) -> URL {
        base.appending(path: topic)
    }

    static func isValidTopic(_ name: String) -> Bool {
        name.wholeMatch(of: /[-_A-Za-z0-9]{1,64}/) != nil
    }

    /// Topics on ntfy.sh are public: anyone who knows the name can read them.
    static func randomTopicName() -> String {
        let alphabet = Array("abcdefghijkmnopqrstuvwxyz23456789")
        return "mac-" + String((0..<12).map { _ in alphabet.randomElement()! })
    }

    static func authorizationHeader(auth: Server.Auth, username: String, secret: String?) -> String? {
        guard let secret, !secret.isEmpty else { return nil }
        switch auth {
        case .none:
            return nil
        case .basic:
            return "Basic " + Data("\(username):\(secret)".utf8).base64EncodedString()
        case .token:
            return "Bearer \(secret)"
        }
    }

    /// `ntfy://ntfy.sh/mytopic` → (https://ntfy.sh, "mytopic").
    /// `?secure=false` selects plain HTTP, matching the Android app's links.
    static func parseSubscribeURL(_ url: URL) -> (base: URL, topic: String)? {
        guard url.scheme?.lowercased() == "ntfy", let host = url.host(), !host.isEmpty else { return nil }
        let topic = url.pathComponents.filter { $0 != "/" }.first ?? ""
        guard isValidTopic(topic) else { return nil }
        let insecure = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.contains { $0.name == "secure" && $0.value == "false" } ?? false
        let port = url.port.map { ":\($0)" } ?? ""
        guard let base = normalizedBaseURL("\(insecure ? "http" : "https")://\(host)\(port)") else { return nil }
        return (base, topic)
    }
}

enum NtfyError: LocalizedError {
    case http(status: Int, message: String?)
    case invalidURL

    var errorDescription: String? {
        switch self {
        case let .http(status, message):
            switch status {
            case 401, 403: "Not authorized (\(status)). Check the server's credentials."
            case 404: "Not found (404). Check the server URL."
            case 429: "Rate limited by the server (429)."
            default: message.map { "\($0) (\(status))" } ?? "Server returned HTTP \(status)."
            }
        case .invalidURL:
            "The URL is not valid."
        }
    }

    /// ntfy errors look like `{"code":40101,"http":401,"error":"unauthorized"}`.
    static func serverMessage(_ data: Data) -> String? {
        struct Body: Decodable { var error: String? }
        return (try? JSONDecoder().decode(Body.self, from: data))?.error
    }
}

/// One-shot requests: publishing, action buttons, connection tests.
struct NtfyClient {
    var session: URLSession = .shared

    func publish(base: URL, topic: String, message: String, authorization: String?) async throws {
        var request = URLRequest(url: NtfyAPI.topicURL(base: base, topic: topic))
        request.httpMethod = "POST"
        request.httpBody = Data(message.utf8)
        request.timeoutInterval = 20
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        try await send(request)
    }

    /// An ntfy `http` action button. Never sends the server's credentials:
    /// the action can point anywhere and carries its own headers.
    func perform(_ action: NtfyMessage.Action) async throws {
        guard let urlString = action.url, let url = URL(string: urlString) else { throw NtfyError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = action.method ?? "POST"
        request.timeoutInterval = 20
        for (name, value) in action.headers ?? [:] { request.setValue(value, forHTTPHeaderField: name) }
        if let body = action.body { request.httpBody = Data(body.utf8) }
        try await send(request)
    }

    /// Checks the server is reachable and, when credentials are set, that they work.
    func testConnection(base: URL, authorization: String?) async throws {
        var health = URLRequest(url: base.appending(path: "v1/health"))
        health.timeoutInterval = 10
        try await send(health)
        if let authorization {
            var account = URLRequest(url: base.appending(path: "v1/account"))
            account.timeoutInterval = 10
            account.setValue(authorization, forHTTPHeaderField: "Authorization")
            try await send(account)
        }
    }

    private func send(_ request: URLRequest) async throws {
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NtfyError.http(status: http.statusCode, message: NtfyError.serverMessage(data))
        }
    }
}
