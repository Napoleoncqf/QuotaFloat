using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using Obj = System.Collections.Generic.Dictionary<string,object>;

class Limit
{
    public string Name;
    public double Left;
    public DateTime? Reset;
    public string Percent {
        get {
            if (Left > 0 && Left < 1) return "<1%";
            if (Left < 100 && Left > 99) return ">99%";
            return Math.Round(Left, MidpointRounding.AwayFromZero) + "%";
        }
    }
    public string Countdown(DateTime now)
    {
        if (!Reset.HasValue) return "";
        var d = Reset.Value - now;
        if (d.TotalSeconds <= 0) return "待更新";
        if (d.TotalDays >= 1) return d.Days + "天 " + d.Hours + "小时";
        if (d.TotalHours >= 1) return d.Hours + "小时 " + d.Minutes + "分";
        return Math.Max(1, (int)Math.Ceiling(d.TotalMinutes)) + "分钟";
    }
}

class Reading
{
    public string Plan = "";
    public List<Limit> Limits = new List<Limit>();
    public Limit Main { get { return Limits.OrderBy(x => x.Left).FirstOrDefault(); } }
    public void Add(string label, double left, DateTime? reset)
    {
        if (Double.IsNaN(left) || left < 0 || left > 100) throw new InvalidDataException();
        Limits.Add(new Limit { Name = label, Left = left, Reset = reset });
    }
    public Reading Validate()
    {
        if (Main == null) throw new InvalidDataException();
        return this;
    }
}

class Unavailable : Exception { public Unavailable(string why) : base(why) {} }

static class Quota
{
    public static readonly string Home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
    public static readonly string Local = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "QuotaFloat");
    public static readonly string[] Names = { "MiniMax", "Antigravity", "Kimi", "Codex", "Cursor", "Claude" };
    static readonly DateTime Epoch = new DateTime(1970,1,1,0,0,0,DateTimeKind.Utc);
    static readonly HttpClient Http = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false, AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate }) {
        Timeout = TimeSpan.FromSeconds(15), MaxResponseContentBufferSize = 1024 * 1024
    };

    public static Obj Parse(string json) { return new JavaScriptSerializer().Deserialize<Obj>(json); }
    static object Field(Obj o, string k) { object v; return o != null && o.TryGetValue(k,out v) ? v : null; }
    static Obj Child(Obj o, string k) { return Field(o,k) as Obj; }
    static IEnumerable<Obj> Items(Obj o, string k) { return (Field(o,k) as IEnumerable ?? new object[0]).OfType<Obj>(); }
    static string Str(Obj o, string k) { return Field(o,k) as string ?? ""; }
    static double Num(Obj o, string k)
    {
        var v = Field(o,k);
        if (v == null || v is bool) throw new InvalidDataException();
        return Convert.ToDouble(v, CultureInfo.InvariantCulture);
    }
    static DateTime? Time(Obj o, string k)
    {
        if (Field(o,k) == null || Equals(Field(o,k),"")) return null;
        DateTime dt;
        if (DateTime.TryParse(Str(o,k), CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out dt)) return dt;
        double n = Num(o,k);
        if (n <= 0) return null;
        return Epoch.AddSeconds(n > 1e11 ? n/1000 : n);
    }
    static Obj Login(string path)
    {
        path = Path.Combine(Home,path);
        if (!File.Exists(path)) throw new Unavailable("未登录");
        return Parse(File.ReadAllText(path));
    }
    static async Task<Obj> Get(string url, string bearer, bool claude = false)
    {
        if (String.IsNullOrWhiteSpace(bearer)) throw new Unavailable("未登录");
        using (var request = new HttpRequestMessage(HttpMethod.Get, url)) {
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
            request.Headers.Accept.ParseAdd("application/json");
            if (claude) request.Headers.Add("anthropic-beta","oauth-2025-04-20");
            using (var response = await Http.SendAsync(request).ConfigureAwait(false)) {
                int code = (int)response.StatusCode;
                if (code == 401 || code == 403) throw new Unavailable("需重新登录");
                if (code == 429) throw new Unavailable("请求过多");
                if (!response.IsSuccessStatusCode) throw new Unavailable("HTTP " + code);
                return Parse(await response.Content.ReadAsStringAsync().ConfigureAwait(false));
            }
        }
    }
    static Obj MiniLogin()
    {
        var records = Child(Login(".minimax/auth/prod/cn/mcode-public/auth.json"), "records");
        return records == null ? null : records.Values.OfType<Obj>().SingleOrDefault();
    }
    public static async Task<Reading> Query(int i)
    {
        if (i == 0) {
            var login = MiniLogin();
            if (Time(login,"expiresAtMs") <= DateTime.UtcNow && Cli.Renew(false)) login = MiniLogin();
            return Mini(await Get("https://www.minimaxi.com/v1/api/openplatform/coding_plan/remains?business=Agent&device_platform=mcode",Str(login,"accessToken")));
        }
        if (i == 1) return Agy(await Cli.Run(true));
        if (i == 2) {
            const string file = ".kimi-code/credentials/kimi-code.json";
            var login = Login(file);
            if (Time(login,"expires_at") <= DateTime.UtcNow && Cli.Renew(true)) login = Login(file);
            return Kimi(await Get("https://api.kimi.com/coding/v1/usages",Str(login,"access_token")));
        }
        if (i == 3) return Codex(await Cli.Run(false));
        if (i == 5) {
            var login = Child(Login(".claude/.credentials.json"),"claudeAiOauth");
            if (Time(login,"expiresAt") <= DateTime.UtcNow) throw new Unavailable("登录已过期");
            return Claude(await Get("https://api.anthropic.com/api/oauth/usage", Str(login,"accessToken"),true));
        }
        throw new ArgumentOutOfRangeException();
    }
    public static Reading Mini(Obj o)
    {
        if (Child(o,"base_resp") != null && Num(Child(o,"base_resp"),"status_code") != 0) throw new Unavailable("请检查登录");
        var m = Items(o,"model_remains").FirstOrDefault();
        var r = new Reading();
        foreach (var t in new[]{"interval","weekly"}) {
            var prefix = "current_" + t + "_";
            if (Equals(Field(m,prefix+"status"),3)) continue;
            double left;
            if (Field(m,prefix+"remaining_percent") != null) left = Num(m,prefix+"remaining_percent");
            else if (Field(m,prefix+"total_count") != null && Num(m,prefix+"total_count") > 0)
                left = Num(m,prefix+"usage_count") / Num(m,prefix+"total_count") * 100;
            else continue;
            r.Add(t=="weekly" ? "每周" : "5 小时", left,Time(m,t=="weekly"?"weekly_end_time":"end_time"));
        }
        return r.Validate();
    }
    public static Reading Kimi(Obj o)
    {
        var r = new Reading();
        var labels = new Dictionary<string,string>{{"limit_5h","5 小时"},{"limit_week","每周"},{"limit_weekly","每周"},{"limit_month_total","月度总量"},{"limit_month_code","月度代码"}};
        foreach (var entry in labels) {
            var d = Child(Child(o,"usages"),entry.Key);
            if (d != null) r.Add(entry.Value,100*(1-Num(d,"used_ratio")),Time(d,"reset_time"));
        }
        if (r.Main == null) {
            var d = Child(o,"usage");
            if (d != null) r.Add("总量",100*Num(d,"remaining")/Num(d,"limit"),Time(d,"resetTime"));
            foreach (var w in Items(o,"limits")) {
                d = Child(w,"detail");
                r.Add(Num(Child(w,"window"),"duration")==300?"5 小时":"周期",100*Num(d,"remaining")/Num(d,"limit"),Time(d,"resetTime"));
            }
        }
        return r.Validate();
    }
    public static Reading Agy(Obj o)
    {
        var r = new Reading { Plan="Gemini" };
        var g = Items(Child(Child(o,"command"),"data"),"groups").FirstOrDefault(x=>Str(x,"name")=="Gemini Models");
        foreach (var b in Items(g,"buckets")) {
            if (Equals(Field(b,"disabled"),true)) continue;
            string window = Str(b,"window");
            r.Add(window=="weekly"?"每周":window=="5h"?"5 小时":window,100*Num(b,"remaining_fraction"), Time(b,"reset_time"));
        }
        return r.Validate();
    }
    public static Reading Codex(Obj o)
    {
        var v = Child(Child(o,"result"),"rateLimits");
        if (Field(o,"error") != null) throw new Unavailable("请检查登录");
        var r = new Reading { Plan=CultureInfo.InvariantCulture.TextInfo.ToTitleCase(Str(v,"planType")) };
        foreach (var key in new[]{"primary","secondary"}) {
            var d = Child(v,key);
            if (d == null) continue;
            var m = Num(d,"windowDurationMins");
            r.Add(m==10080?"每周":m==300?"5 小时":m+" 分钟",100-Num(d,"usedPercent"), Time(d,"resetsAt"));
        }
        return r.Validate();
    }
    public static Reading Claude(Obj o)
    {
        var r = new Reading();
        foreach (var key in new[]{"five_hour","seven_day"}) {
            var d = Child(o,key);
            if (d != null) r.Add(key=="five_hour"?"5 小时":"每周",100-Num(d,"utilization"),Time(d,"resets_at"));
        }
        return r.Validate();
    }
    public static Reading CursorUsage(Obj o)
    {
        var r = new Reading { Plan=CultureInfo.InvariantCulture.TextInfo.ToTitleCase(Str(o,"membershipType")) };
        var usage = Child(o,"individualUsage");
        var plan = Child(usage,"plan");
        if (plan == null || Equals(Field(plan,"enabled"),false)) plan = Child(usage,"overall");
        var end = Time(o,"billingCycleEnd");
        if (Equals(Field(plan,"enabled"),false)) throw new InvalidDataException();
        if (Field(plan,"totalPercentUsed") == null && Field(plan,"limit") != null && Num(plan,"limit")>0)
            r.Add("订阅周期",100-Math.Min(100,100*Num(plan,"used")/Num(plan,"limit")),end);
        foreach (var pair in new Dictionary<string,string>{{"totalPercentUsed","订阅周期"},{"autoPercentUsed","Auto"},{"apiPercentUsed","API"}})
            if (Field(plan,pair.Key)!=null) r.Add(pair.Value,100-Math.Min(100,Num(plan,pair.Key)),end);
        return r.Validate();
    }
}

static class Cli
{
    // Keep renewal and refresh-token rotation inside the original clients.
    public static bool Renew(bool kimi)
    {
        var python=Path.Combine(Quota.Home,".local/share/ai-team/venv/Scripts/python.exe");
        if (!File.Exists(python) || !File.Exists(Path.Combine(Quota.Home,".agents/skills/ai-team/scripts/quota.py"))) return false;
        string code="import sys;from pathlib import Path;sys.path.insert(0,str(Path.home()/'.agents/skills/ai-team/scripts'));import quota;"+
            "sys.exit(0 if quota.probe('"+(kimi?"kimi":"minimax-code")+"').get('remaining_percent') else 1)";
        var info=new ProcessStartInfo(python,"-I -B -c \""+code+"\"") {
            UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=Quota.Local,
            RedirectStandardError=true,RedirectStandardOutput=true
        };
        using(var p=Process.Start(info)) {
            p.BeginErrorReadLine(); p.BeginOutputReadLine();
            if (p.WaitForExit(75000)) return p.ExitCode==0;
            p.Kill();
            throw new Unavailable("续期超时");
        }
    }
    static string CodexPath()
    {
        var npm = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),@"npm\node_modules\@openai\codex\node_modules\@openai\codex-win32-x64\vendor\x86_64-pc-windows-msvc\bin\codex.exe");
        if (File.Exists(npm)) return npm;
        foreach (string dir in Environment.GetEnvironmentVariable("PATH").Split(';')) {
            if (String.IsNullOrWhiteSpace(dir) || !Path.IsPathRooted(dir)) continue;
            string f = Path.Combine(dir,"codex.exe");
            if (File.Exists(f)) return f;
        }
        throw new Unavailable("未找到 CLI");
    }
    public static async Task<Obj> Run(bool agy)
    {
        string path = agy ? Path.Combine(Quota.Home,".gemini/bin/agy.exe") : CodexPath();
        if (!File.Exists(path)) throw new Unavailable("未找到 CLI");
        var info = new ProcessStartInfo(path,agy?"usage --json":"app-server") {
            WorkingDirectory=Quota.Local, UseShellExecute=false, CreateNoWindow=true,
            RedirectStandardOutput=true, RedirectStandardError=true, RedirectStandardInput=true, StandardOutputEncoding=Encoding.UTF8
        };
        using (var p = Process.Start(info)) {
            p.BeginErrorReadLine();
            try {
                var result = Read(p,agy);
                if (await Task.WhenAny(result,Task.Delay(25000)) != result) throw new Unavailable("查询超时");
                return await result;
            } finally {
                p.StandardInput.Close();
                if (!p.WaitForExit(800)) {
                    try { p.Kill(); } catch (InvalidOperationException) { }
                }
            }
        }
    }
    static async Task<Obj> Read(Process p, bool agy)
    {
        if (agy) {
            var json = await p.StandardOutput.ReadToEndAsync();
            if (String.IsNullOrWhiteSpace(json)) throw new Unavailable("检查 agy 登录");
            return Quota.Parse(json);
        }
        p.StandardInput.WriteLine(@"{""id"":1,""method"":""initialize"",""params"":{""clientInfo"":{""name"":""quota_float"",""version"":""1.0""}}}");
        string line;
        while ((line = await p.StandardOutput.ReadLineAsync()) != null) {
            var msg = Quota.Parse(line);
            if (!msg.ContainsKey("id")) continue;
            if (Equals(msg["id"],2)) return msg;
            if (Equals(msg["id"],1)) {
                if (msg.ContainsKey("error")) throw new Unavailable("CLI 初始化失败");
                p.StandardInput.WriteLine(@"{""method"":""initialized""}");
                p.StandardInput.WriteLine(@"{""id"":2,""method"":""account/rateLimits/read"",""params"":{}}");
            }
        }
        throw new Unavailable("CLI 未响应");
    }
}
