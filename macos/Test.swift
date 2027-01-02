import Foundation

@main
struct Tests {
    static func main() async throws {
        func check(_ p: Provider, _ string: String, _ expected: [String]) throws {
            let result = try limits(p, object(Data(string.utf8)))
            precondition(result.map(\.percent) == expected, p.rawValue)
        }
        try check(.mini, #"{"model_remains":[{"current_interval_remaining_percent":89,"current_weekly_remaining_percent":16,"weekly_end_time":1893456000000}]}"#, ["16%","89%"])
        try check(.agy, #"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.85},{"window":"5h","disabled":true,"remaining_fraction":0}]}]}}}"#, ["85%"])
        try check(.kimi, #"{"usages":{"limit_month_total":{"used_ratio":0.24},"limit_5h":{"used_ratio":0.001}}}"#, ["76%",">99%"])
        try check(.codex, #"{"result":{"rateLimits":{"primary":{"windowDurationMins":300,"usedPercent":99.9},"secondary":{"windowDurationMins":10080,"usedPercent":10}}}}"#, ["<1%","90%"])
        try check(.cursor, #"{"individualUsage":{"plan":{"totalPercentUsed":0,"autoPercentUsed":35}}}"#, ["65%","100%"])
        try check(.claude, #"{"seven_day":{"utilization":100}}"#, ["0%"])
        precondition(Provider.cursor.rawValue == "Cursor" && Provider.cursor.id == "Cursor")
        precondition(Provider.cursor.name == "Grok Build" && Provider.cursor.menuName == "Grok Build")
        precondition(Provider(persisted: "Cursor") == .cursor && Provider(persisted: "cursor") == .cursor)
        precondition(Provider(persisted: "Grok Build") == .cursor)
        precondition(Provider.mini.name == "MiniMax" && Provider.agy.name == "Antigravity · Gemini")
        precondition(Provider.agy.menuName == "Antigravity" && Provider.kimi.menuName == "Kimi")
        precondition(Provider.codex.menuName == "Codex" && Provider.claude.menuName == "Claude")
        precondition(Provider.allCases.map(\.rawValue) == ["MiniMax","Antigravity","Kimi","Codex","Cursor","Claude"])
        precondition(Provider(persisted: "Claude") == .claude && Provider(persisted: "Nope") == nil)
        for value in ["https://cursor.com/dashboard", "https://cursor.com/dashboard/", "https://cursor.com/dashboard/usage",
                      "https://grok.com/dashboard", "https://grok.com/dashboard/", "https://grok.com/dashboard/usage?tab=1"] {
            precondition(dashboardURL(URL(string: value)), value)
        }
        for value in ["https://cursor.com/login", "https://grok.com/", "https://www.cursor.com/dashboard",
                      "http://cursor.com/dashboard", "https://cursor.com/dashboardx", "https://example.com/dashboard"] {
            precondition(!dashboardURL(URL(string: value)), value)
        }
        precondition(!dashboardURL(nil))
        precondition(dashboardRoots("cursor.com") == ["/api"] && dashboardRoots("CURSOR.COM") == ["/api"])
        precondition(dashboardRoots("grok.com") == ["/dashboard/api", "/api"])
        let cursorScript = dashboardScript(URL(string: "https://cursor.com/dashboard")!)
        let grokScript = dashboardScript(URL(string: "https://grok.com/dashboard/usage")!)
        precondition(cursorScript.contains("'/api'") && !cursorScript.contains("/dashboard/api"))
        precondition(grokScript.contains("'/dashboard/api'") && grokScript.contains("'/api'"))
        precondition(cursorScript.contains("https://cursor.com") && cursorScript.contains("https://grok.com"))
        precondition(grokScript.contains("/usage-summary") && grokScript.contains("/dashboard/get-current-period-usage"))
        try check(.cursor, #"{"billingCycleEnd":"2030-01-01T00:00:00.000Z","individualUsage":{"plan":{"totalPercentUsed":24}}}"#, ["76%"])
        precondition(date("2030-01-01T00:00:00.000Z") == date(1893456000000))
        precondition(date(1893456000) == date(1893456000000))
        for provider in Provider.allCases {
            do { _ = try limits(provider, [:]); fatalError("Accepted missing quota") } catch Issue.invalid {}
        }
        for value in ["true","-1","101"] {
            do { try check(.claude, "{\"five_hour\":{\"utilization\":\(value)}}", []); fatalError("Accepted invalid usage") }
            catch Issue.invalid {}
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await checkKimi(dir)
        let fake = dir.appendingPathComponent("fixture")
        let script = #"""
        #!/bin/sh
        set -eu
        if [ "$1" = "app-server" ]; then
          read -r line
          echo "$line" | grep -q initialize
          echo '{"id":1,"result":{}}'
          read -r notification
          read -r request
          echo "$request" | grep -q 'rateLimits'
          echo '{"method":"notification"}'
          echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":11,"windowDurationMins":300}}}}'
        else
          test "$1" = usage
          test "$2" = --json
          echo '{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.82}]}]}}}'
        fi
        """#
        try script.write(to:fake,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:fake.path)
        let codex = try Clients.cli(.codex,executable:fake)
        let agy = try Clients.cli(.agy,executable:fake)
        precondition(codex.first?.percent == "89%" && agy.first?.percent == "82%")
        print("Six quota parsers, reset timestamps, invalid readings and two CLI fixtures passed")
    }

    static func checkKimi(_ home: URL) async throws {
        let file = home.appendingPathComponent(".kimi-code/credentials/kimi-code.json")
        let module = home.appendingPathComponent(".agents/skills/ai-team/scripts/quota.py")
        let python = home.appendingPathComponent(".local/share/ai-team/venv/bin/python3")
        for path in [file,module,python] {
            try FileManager.default.createDirectory(at:path.deletingLastPathComponent(),withIntermediateDirectories:true)
        }
        func read() throws -> KimiQuota.Login { try KimiQuota.login(home:home) }
        func save(_ value: String, expired: Bool) throws {
            let expiry = Date().timeIntervalSince1970 + (expired ? -60 : 600)
            try JSONSerialization.data(withJSONObject:["access_token":value,"expires_at":expiry]).write(to:file)
        }
        let ok = [Limit(name:"5 小时",left:77,reset:nil)]
        var calls = 0, requests = [String]()
        func rotate() throws {
            calls += 1
            try save("new", expired:false)
        }
        try save("old",expired:true)
        _ = try await KimiQuota.query(read:read,renew:rotate) { requests.append($0); return ok }
        precondition(calls == 1 && requests == ["new"])
        _ = try await KimiQuota.query(read:read,renew:rotate) { requests.append($0); return ok }
        precondition(calls == 1 && requests == ["new","new"])
        try save("old",expired:false)
        requests = []
        _ = try await KimiQuota.query(read:read,renew:rotate) { value in
            requests.append(value)
            if value == "old" { return try Clients.response(.kimi,status:401,data:Data()) }
            return ok
        }
        precondition(calls == 2 && requests == ["old","new"])
        for (code,issue) in [(403,Issue.forbidden),(429,.busy),(503,.network)] {
            do {
                _ = try await KimiQuota.query(read:read,renew:rotate) { _ in try Clients.response(.kimi,status:code,data:Data()) }
                fatalError("Unexpected success")
            } catch let e as Issue { precondition(e == issue) }
        }
        precondition(calls == 2)
        try save("old",expired:false)
        do {
            _ = try await KimiQuota.query(read:read,renew:rotate) { _ in throw Issue.expired }
            fatalError("Repeated 401 must fail")
        } catch Issue.expired {}
        precondition(calls == 3)
        _ = try await KimiQuota.query(read:read,renew:rotate) { value in
            if value == "new" {
                try save("from-client",expired:false)
                throw Issue.expired
            }
            precondition(value == "from-client")
            return ok
        }
        precondition(calls == 3)
        try save("old",expired:true)
        do {
            _ = try await KimiQuota.query(read:read,renew:{try KimiQuota.runProbe(home:home)}) { _ in fatalError("Stale token reused") }
            fatalError("Missing helper")
        } catch Issue.noHelper {}
        try Data().write(to:module)
        let stub = #"""
        #!/bin/sh
        set -eu
        test "$1" = -I
        test "$2" = -B
        test "$3" = -c
        echo "$4" | grep -q 'quota.probe("kimi")'
        test -f "$5/quota.py"
        """#
        try stub.write(to:python,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:python.path)
        try KimiQuota.runProbe(home:home)
        do {
            _ = try await KimiQuota.query(read:read,renew:{}) { _ in fatalError("Stale token reused") }
            fatalError("Unchanged expired login")
        } catch Issue.renewal {}
        print("Kimi expiry, concurrent state, retry bounds, status mapping and helper fixture passed")
    }
}
