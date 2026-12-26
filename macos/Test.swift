import Foundation

@main
struct Tests {
    static func main() throws {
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
}
