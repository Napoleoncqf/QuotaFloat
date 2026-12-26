import Foundation

enum KimiQuota {
    struct Login {
        let token: String
        let expiresAt: Date?
        let managed: Bool
        var expired: Bool { (expiresAt ?? .distantFuture) <= Date() }
    }

    static func login(home: URL = Clients.home) throws -> Login {
        for folder in [".kimi-code", ".kimi"] {
            let file = home.appendingPathComponent(folder + "/credentials/kimi-code.json")
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            guard let data = try? Data(contentsOf: file) else { throw Issue.access }
            let auth = try object(data)
            guard let token = auth["access_token"] as? String, !token.isEmpty else { throw Issue.missing }
            return Login(token: token, expiresAt: date(auth["expires_at"]), managed: folder == ".kimi-code")
        }
        throw Issue.missing
    }

    static func query(read: () throws -> Login = { try login() },
                      renew: () async throws -> Void = {
                          try await Task.detached(priority: .utility) { try runProbe() }.value
                      },
                      fetch: (String) async throws -> [Limit]) async throws -> [Limit] {
        let first = try read()
        if !first.expired {
            do { return try await fetch(first.token) }
            catch Issue.expired { /* A 401 can precede the local expiry time. */ }
        }

        // A running Kimi client may already have rotated the token.
        let current = try read()
        guard current.managed == first.managed else { throw Issue.missing }
        if current.token != first.token && !current.expired { return try await fetch(current.token) }
        guard first.managed else { throw Issue.noHelper }
        var failure: Error?
        do { try await renew() } catch { failure = error }

        // A CLI update can succeed even if the status panel format has changed.
        let updated = try read()
        guard updated.managed else { throw Issue.missing }
        if updated.expired || updated.token == first.token {
            if let failure { throw failure }
            throw updated.expired ? Issue.renewal : Issue.expired
        }
        return try await fetch(updated.token)
    }

    static func runProbe(home: URL = Clients.home, timeout: TimeInterval = 35) throws {
        let root = home.appendingPathComponent(".local/share/ai-team")
        let python = root.appendingPathComponent("venv/bin/python3")
        let module = home.appendingPathComponent(".agents/skills/ai-team/scripts/quota.py")
        guard FileManager.default.isExecutableFile(atPath:python.path),
              FileManager.default.isReadableFile(atPath:module.path) else { throw Issue.noHelper }

        // Use only the local CLI's /usage path. Kimi owns its refresh token and file locking.
        let process = Process()
        process.executableURL = python
        process.currentDirectoryURL = root
        process.arguments = ["-I", "-B", "-c", """
            import sys
            sys.path.insert(0, sys.argv[1])
            import quota
            result = quota.probe("kimi")
            if result.get("remaining_percent"):
                sys.exit(0)
            reason = str(result.get("reason", "")).lower()
            sys.exit(2 if "kimi login" in reason else 1)
            """, module.deletingLastPathComponent().path]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { throw Issue.renewal }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            if process.isRunning { process.terminate() }
            throw Issue.timeout
        }
        guard process.terminationReason == .exit else { throw Issue.renewal }
        switch process.terminationStatus {
        case 0: return
        case 2: throw Issue.expired
        default: throw Issue.renewal
        }
    }
}
