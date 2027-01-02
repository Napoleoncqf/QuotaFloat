import Foundation

typealias JSON = [String: Any]

enum Provider: String, CaseIterable, Identifiable {
    case mini = "MiniMax", agy = "Antigravity", kimi = "Kimi", codex = "Codex", cursor = "Cursor", claude = "Claude"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .agy: return "Antigravity · Gemini"
        case .cursor: return "Grok Build"
        default: return rawValue
        }
    }
    var menuName: String { self == .cursor ? name : rawValue }
    init?(persisted value: String) {
        if let known = Provider(rawValue: value) { self = known; return }
        if value == "cursor" || value == "Grok Build" { self = .cursor; return }
        return nil
    }
}

func dashboardURL(_ url: URL?) -> Bool {
    guard let url, url.scheme?.lowercased() == "https",
          let host = url.host?.lowercased(), host == "cursor.com" || host == "grok.com" else { return false }
    return url.path == "/dashboard" || url.path.hasPrefix("/dashboard/")
}

func dashboardRoots(_ host: String?) -> [String] {
    host?.lowercased() == "grok.com" ? ["/dashboard/api", "/api"] : ["/api"]
}

func dashboardScript(_ url: URL) -> String {
    let roots = dashboardRoots(url.host).map { "'\($0)'" }.joined(separator: ",")
    return """
    if (location.origin !== 'https://cursor.com' && location.origin !== 'https://grok.com') return null;
    if (location.pathname !== '/dashboard' && !location.pathname.startsWith('/dashboard/')) return null;
    const roots = [\(roots)];
    async function read(path, init) {
        try {
            const response = await fetch(path, init);
            return response.ok ? await response.json() : null;
        } catch { return null; }
    }
    for (const root of roots) {
        const summary = await read(root + '/usage-summary', {redirect:'error'});
        if (!summary) continue;
        const {billingCycleEnd, individualUsage, membershipType} = summary;
        const plan = individualUsage?.plan;
        if (!plan?.totalPercentUsed || membershipType?.startsWith('unified_')) {
            const period = await read(root + '/dashboard/get-current-period-usage',
                {method:'POST',headers:{'Content-Type':'application/json'},body:'{}',redirect:'error'});
            if (period?.planUsage && period.billingCycleEnd)
                return {billingCycleEnd:period.billingCycleEnd,individualUsage:{plan:period.planUsage}};
        }
        if (billingCycleEnd || plan || individualUsage?.overall)
            return {billingCycleEnd,individualUsage:{plan,overall:individualUsage?.overall}};
    }
    return null;
    """
}

enum Issue: String, Error {
    case missing = "未登录", expired = "需要重新登录", connect = "连接账户", keychain = "授权钥匙串"
    case cli = "未找到 CLI", command = "请检查 CLI 登录", network = "连接失败", timeout = "查询超时"
    case invalid = "未取得额度", busy = "稍后再试", access = "无法读取登录状态"
    case forbidden = "额度接口拒绝访问", renewal = "Kimi 续期失败", noHelper = "需在 Kimi Code 刷新"
}

struct Limit {
    let name: String
    let left: Double
    let reset: Date?

    var percent: String {
        if left > 0 && left < 1 { return "<1%" }
        if left > 99 && left < 100 { return ">99%" }
        return "\(Int(left.rounded()))%"
    }
    func countdown(_ now: Date) -> String {
        guard let reset else { return "" }
        let seconds = reset.timeIntervalSince(now)
        if seconds <= 0 { return "待更新" }
        let minutes = Int(seconds / 60)
        if minutes >= 1440 { return "\(minutes / 1440)天 \(minutes / 60 % 24)小时" }
        if minutes >= 60 { return "\(minutes / 60)小时 \(minutes % 60)分" }
        return "\(max(minutes, 1))分钟"
    }
}

func object(_ data: Data) throws -> JSON {
    guard let value = try? JSONSerialization.jsonObject(with: data) as? JSON else { throw Issue.invalid }
    return value
}

func number(_ value: Any?) -> Double? {
    if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite { return n.doubleValue }
    if let s = value as? String, let n = Double(s), n.isFinite { return n }
    return nil
}

func date(_ value: Any?) -> Date? {
    if let n = number(value), n > 0, n < 1e14 { return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n) }
    guard let string = value as? String else { return nil }
    let f = ISO8601DateFormatter()
    if let d = f.date(from: string) { return d }
    f.formatOptions.insert(.withFractionalSeconds)
    return f.date(from: string)
}

func limits(_ provider: Provider, _ data: JSON) throws -> [Limit] {
    var result = [Limit]()
    func add(_ label: String, _ remaining: Double?, _ time: Any?) throws {
        guard let n = remaining, (0...100).contains(n) else { throw Issue.invalid }
        result.append(Limit(name: label, left: n, reset: date(time)))
    }
    switch provider {
    case .mini:
        if let resp = data["base_resp"] as? JSON, number(resp["status_code"]) != 0 { throw Issue.expired }
        guard let m = (data["model_remains"] as? [JSON])?.first else { throw Issue.invalid }
        for (key, name, end) in [("interval","5 小时","end_time"), ("weekly","每周","weekly_end_time")] {
            let p = "current_\(key)_"
            if number(m[p+"status"]) == 3 { continue }
            if let left = number(m[p+"remaining_percent"]) {
                try add(name, left, m[end])
            } else if let total = number(m[p+"total_count"]), total > 0, let left = number(m[p+"usage_count"]) {
                try add(name, left / total * 100, m[end])
            }
        }
    case .agy:
        let body = (data["command"] as? JSON)?["data"] as? JSON
        let groups = body?["groups"] as? [JSON]
        let gemini = groups?.first { $0["name"] as? String == "Gemini Models" }
        for b in gemini?["buckets"] as? [JSON] ?? [] where b["disabled"] as? Bool != true {
            let key = b["window"] as? String ?? "周期"
            try add(key == "weekly" ? "每周" : key == "5h" ? "5 小时" : key,
                    number(b["remaining_fraction"]).map { $0 * 100 }, b["reset_time"])
        }
    case .kimi:
        let usage = data["usages"] as? JSON
        for (key, name) in [("limit_5h","5 小时"), ("limit_week","每周"), ("limit_weekly","每周"),
                            ("limit_month_total","月度总量"), ("limit_month_code","月度代码")] {
            if let d = usage?[key] as? JSON {
                try add(name, number(d["used_ratio"]).map { (1 - $0) * 100 }, d["reset_time"])
            }
        }
        if result.isEmpty {
            func legacy(_ d: JSON, _ label: String) throws {
                guard let total = number(d["limit"]), total > 0, let left = number(d["remaining"]) else { throw Issue.invalid }
                try add(label, left / total * 100, d["resetTime"])
            }
            if let d = data["usage"] as? JSON { try legacy(d, "总量") }
            for w in data["limits"] as? [JSON] ?? [] {
                if let d = w["detail"] as? JSON {
                    try legacy(d, number((w["window"] as? JSON)?["duration"]) == 300 ? "5 小时" : "周期")
                }
            }
        }
    case .codex:
        if data["error"] != nil { throw Issue.command }
        let r = (data["result"] as? JSON)?["rateLimits"] as? JSON
        for key in ["primary", "secondary"] {
            guard let w = r?[key] as? JSON else { continue }
            let mins = number(w["windowDurationMins"])
            try add(mins == 10080 ? "每周" : mins == 300 ? "5 小时" : "周期",
                    number(w["usedPercent"]).map { 100 - $0 }, w["resetsAt"])
        }
    case .cursor:
        let u = data["individualUsage"] as? JSON
        var plan = u?["plan"] as? JSON
        if plan == nil || plan?["enabled"] as? Bool == false { plan = u?["overall"] as? JSON }
        guard let d = plan, d["enabled"] as? Bool != false else { throw Issue.invalid }
        let end = data["billingCycleEnd"]
        if number(d["totalPercentUsed"]) == nil, let used = number(d["used"]), let total = number(d["limit"]), total > 0 {
            try add("订阅周期", max(0, 100 - used / total * 100), end)
        }
        for (key, label) in [("totalPercentUsed","订阅周期"), ("autoPercentUsed","Auto"), ("apiPercentUsed","API")] {
            if let used = number(d[key]) { try add(label, max(0,100 - used), end) }
        }
    case .claude:
        for (key, name) in [("five_hour","5 小时"), ("seven_day","每周")] {
            if let d = data[key] as? JSON, let used = number(d["utilization"]) {
                try add(name, 100 - used, d["resets_at"])
            }
        }
    }
    guard !result.isEmpty else { throw Issue.invalid }
    return result.sorted { $0.left < $1.left }
}
