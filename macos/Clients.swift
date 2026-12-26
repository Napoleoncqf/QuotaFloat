import Foundation
import Security
import LocalAuthentication
import CryptoKit

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum Clients {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let dirs = [".local/bin", ".gemini/bin", ".volta/bin", ".npm-global/bin", ".bun/bin"]
        .map { home.appendingPathComponent($0).path } +
        ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 18
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    static func query(_ provider: Provider, interactive: Bool) async throws -> [Limit] {
        if provider == .codex || provider == .agy {
            return try await Task.detached(priority: .utility) { try cli(provider) }.value
        }
        if provider == .kimi {
            return try await KimiQuota.query { token in
                try await fetch(.kimi, URL(string:"https://api.kimi.com/coding/v1/usages")!, token)
            }
        }
        let (endpoint, token) = try credentials(provider, interactive: interactive)
        return try await fetch(provider, endpoint, token)
    }

    private static func fetch(_ provider: Provider, _ endpoint: URL, _ token: String) async throws -> [Limit] {
        guard !token.isEmpty else { throw Issue.missing }
        var req = URLRequest(url: endpoint, timeoutInterval: 15)
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if provider == .claude { req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta") }
        let (data, reply) = try await session.data(for: req)
        return try response(provider, status:(reply as? HTTPURLResponse)?.statusCode, data:data)
    }

    static func response(_ provider: Provider, status: Int?, data: Data) throws -> [Limit] {
        switch status {
        case 200: return try limits(provider, object(data))
        case 401: throw Issue.expired
        case 403: throw Issue.forbidden
        case 429: throw Issue.busy
        default: throw Issue.network
        }
    }

    private static func credentials(_ p: Provider, interactive: Bool) throws -> (URL, String) {
        func file(_ path: String) throws -> JSON? {
            let url = home.appendingPathComponent(path)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            guard let data = try? Data(contentsOf: url) else { throw Issue.access }
            return try object(data)
        }
        func keychain(_ service: String, _ account: String?, _ key: String) throws -> JSON {
            let pref = "keychain." + p.id
            guard interactive || UserDefaults.standard.bool(forKey: pref) else { throw Issue.keychain }
            var query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            if let account { query[kSecAttrAccount as String] = account }
            if !interactive {
                let context = LAContext()
                context.interactionNotAllowed = true
                query[kSecUseAuthenticationContext as String] = context
            }
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            guard status == errSecSuccess, let data = item as? Data else {
                throw status == errSecItemNotFound ? Issue.missing : Issue.keychain
            }
            let record = try object(data)
            let value = record[key] as? JSON ?? record
            guard value["accessToken"] is String || value["records"] != nil else { throw Issue.invalid }
            UserDefaults.standard.set(true, forKey: pref)
            return value
        }
        switch p {
        case .mini:
            let auth: JSON
            if let stored = try file(".minimax/auth/prod/cn/mcode-public/auth.json") {
                auth = stored
            } else {
                let namespace = home.appendingPathComponent(".minimax/auth").path + "\u{0}mcode-public"
                let account = Data(SHA256.hash(data: Data(namespace.utf8))).base64EncodedString()
                    .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                    .replacingOccurrences(of: "=", with: "")
                auth = try keychain("com.minimax.mcode.oauth.prod.cn", account, "record")
            }
            let records = auth["records"] as? JSON
            let entry = records?.count == 1 ? records?.values.first as? JSON : auth
            guard let token = entry?["accessToken"] as? String else { throw Issue.missing }
            return (URL(string: "https://www.minimaxi.com/v1/api/openplatform/coding_plan/remains?business=Agent&device_platform=mcode")!, token)
        case .claude:
            let auth = try (file(".claude/.credentials.json")?["claudeAiOauth"] as? JSON)
                ?? keychain("Claude Code-credentials", nil, "claudeAiOauth")
            guard let token = auth["accessToken"] as? String else { throw Issue.missing }
            if let expiry = date(auth["expiresAt"]), expiry <= Date() { throw Issue.expired }
            return (URL(string: "https://api.anthropic.com/api/oauth/usage")!, token)
        default: throw Issue.invalid
        }
    }

    static func cli(_ provider: Provider, executable: URL? = nil) throws -> [Limit] {
        let codex = provider == .codex
        let name = codex ? "codex" : "agy"
        var paths = dirs.map { $0 + "/" + name }
        if codex { paths += ["/Applications/Codex.app/Contents/Resources/codex", home.path + "/Applications/Codex.app/Contents/Resources/codex"] }
        guard let url = executable ?? paths.first(where: FileManager.default.isExecutableFile(atPath:)).map({ URL(fileURLWithPath: $0) })
        else { throw Issue.cli }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = url
        process.arguments = codex ? ["app-server"] : ["usage", "--json"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.currentDirectoryURL = home
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = dirs.joined(separator: ":")
        process.environment = env
        try process.run()
        let deadline = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 25, execute: deadline)
        defer {
            deadline.cancel()
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
        }
        if !codex {
            try input.fileHandleForWriting.close()
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            if data.isEmpty { throw Issue.command }
            return try limits(.agy, object(data))
        }
        func send(_ request: JSON) throws {
            var line = try JSONSerialization.data(withJSONObject: request)
            line.append(10)
            try input.fileHandleForWriting.write(contentsOf: line)
        }
        try send(["id": 1, "method": "initialize", "params": ["clientInfo": ["name":"quota_float", "version":"1.1.0"]]])
        var buffer = Data()
        while buffer.count < 1_048_576 {
            let bytes = output.fileHandleForReading.availableData
            if bytes.isEmpty { throw Issue.command }
            buffer.append(bytes)
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer.prefix(upTo: end)
                buffer.removeSubrange(...end)
                guard let reply = try? object(line), let id = number(reply["id"]) else { continue }
                if id == 2 { return try limits(.codex, reply) }
                if id == 1 {
                    if reply["error"] != nil { throw Issue.command }
                    try send(["method":"initialized"])
                    try send(["id":2, "method":"account/rateLimits/read", "params":JSON()])
                }
            }
        }
        throw Issue.invalid
    }
}
