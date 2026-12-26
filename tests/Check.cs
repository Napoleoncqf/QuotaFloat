using System;
using System.IO;
using System.Net;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Drawing;

class Check
{
    static void Assert(bool ok) { if (!ok) throw new Exception("quota assertion failed"); }

    [STAThread]
    static void Main(string[] args)
    {
        ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
        Directory.CreateDirectory(Quota.Local);
        if (args.Contains("icon")) { Widget.SaveIcon(); return; }
        if (args.Contains("renew")) {
            Assert(Cli.Renew(true));
            Console.WriteLine("Kimi status OK");
            Assert(Cli.Renew(false));
            Console.WriteLine("MiniMax status OK");
            return;
        }
        if (args.Contains("cursor")) {
            if (File.Exists(CursorLogin.Flag) || Directory.Exists(Path.Combine(Quota.Local,"CursorWeb"))) throw new Exception("requires a fresh profile");
            Application.EnableVisualStyles();
            var context=new ApplicationContext();
            EventHandler start=null;
            start=async delegate {
                Application.Idle-=start;
                using (File.Create(CursorLogin.Flag)) {}
                try { await CursorLogin.Query(false); Environment.ExitCode=1; }
                catch(Unavailable ex) {
                    Console.WriteLine("Cursor signed out: "+ex.Message);
                    if(ex.Message!="需重新连接") Environment.ExitCode=1;
                } catch(Exception ex) { Console.WriteLine(ex.GetType().Name); Environment.ExitCode=1; }
                finally { File.Delete(CursorLogin.Flag); context.ExitThread(); }
            };
            Application.Idle+=start;
            Application.Run(context);
            return;
        }
        var k = Quota.Kimi(Quota.Parse(@"{""usages"":{""limit_month_total"":{""used_ratio"":0.2375},""limit_5h"":{""used_ratio"":0}}}"));
        Assert(k.Main.Percent=="76%" && k.Limits.Count==2);
        var m = Quota.Mini(Quota.Parse(@"{""model_remains"":[{""current_weekly_remaining_percent"":15,""current_interval_remaining_percent"":100,""weekly_end_time"":1893456000000}]}"));
        Assert(m.Main.Percent=="15%" && m.Main.Reset.Value.Year==2030);
        var c = Quota.CursorUsage(Quota.Parse(@"{""individualUsage"":{""plan"":{""totalPercentUsed"":0}}}"));
        Assert(c.Main.Percent=="100%");
        Assert(Quota.CursorUsage(Quota.Parse(@"{""individualUsage"":{""overall"":{""limit"":20,""used"":5}}}")).Main.Percent=="75%");
        Assert(Quota.Claude(Quota.Parse(@"{""seven_day"":{""utilization"":100}}")).Main.Percent=="0%");
        Assert(Quota.Codex(Quota.Parse(@"{""result"":{""rateLimits"":{""primary"":{""windowDurationMins"":300,""usedPercent"":99.6}}}}")).Main.Percent=="<1%");
        var a = Quota.Agy(Quota.Parse(@"{""command"":{""data"":{""groups"":[{""name"":""Gemini Models"",""buckets"":[{""window"":""weekly"",""remaining_fraction"":0.88},{""window"":""5h"",""remaining_fraction"":0,""disabled"":true}]}]}}}"));
        Assert(a.Main.Percent=="88%");
        try { Quota.Kimi(Quota.Parse("{}")); Assert(false); } catch(InvalidDataException) {}
        try { Quota.Claude(Quota.Parse(@"{""five_hour"":{""utilization"":-2}}")); Assert(false); } catch(InvalidDataException) {}
        Console.WriteLine("Unit checks passed");
        if (args.Contains("demo")) {
            var mock = new Reading[] {m,a,k,new Reading {Plan="Plus"},c,null};
            mock[3].Add("每周",64,null);
            var hours = new[]{53,122,360,82,205};
            for (int i=0;i<hours.Length;i++) {
                foreach (var limit in mock[i].Limits)
                    limit.Reset=DateTime.UtcNow.AddHours(limit.Name=="5 小时"?3:hours[i]).AddMinutes(15);
            }
            var folder = ".agent/work/QF01/demo";
            Directory.CreateDirectory(folder);
            using (var demo=new Widget(true)) demo.Proof(mock,new string[]{null,null,null,null,null,"未登录"},folder);
            return;
        }
        if (!args.Contains("live")) return;
        var results = new Reading[6];
        var errors = new string[6];
        errors[4]="连接账户";
        var jobs = new[]{0,1,2,3,5}.Select(async i=>{
            try {
                var r = results[i] = await Quota.Query(i);
                Console.WriteLine("{0} {1} {2} {3}",Quota.Names[i],r.Plan,r.Main.Percent,r.Main.Countdown(DateTime.UtcNow));
            } catch(Exception e) {
                errors[i]=e is Unavailable ? e.Message : e.GetType().Name;
                Console.WriteLine("{0}: {1} {2}",Quota.Names[i],errors[i],e.InnerException==null?"":e.InnerException.GetType().Name);
            }
        });
        Task.WaitAll(jobs.ToArray());
        using (var sample=new Widget(true)) sample.Proof(results,errors);
        if (results.Take(4).Any(x=>x==null)) Environment.ExitCode=1;
    }
}

partial class Widget
{
    public static void SaveIcon()
    {
        using (var icon=MakeIcon())
        using (var file=File.Create("QuotaFloat.ico")) icon.Save(file);
    }
    public void Proof(Reading[] data,string[] errors,string folder=".agent/work/QF01")
    {
        for(int i=0;i<rows.Length;i++) {
            rows[i].Value=data[i]; rows[i].Error=errors[i]; rows[i].Updated=DateTime.UtcNow;
        }
        PopulateMenu();
        PopulateMenu();
        if (menu.Items.Count<8) throw new Exception("menu");
        foreach (var name in new[]{"compact","open","details","stale"}) {
            prefs.Open=name!="compact";
            detail=name=="details"?2:-1;
            if(name=="stale") rows[0].Error="网络错误";
            if(name=="stale" && data[0]!=null && !rows[0].Stale) throw new Exception("stale");
            ResizePanel(false);
            if(Hit(new Point(Width-Px(16),Px(20)))!=9) throw new Exception("collapse");
            if(prefs.Open && Hit(new Point(Px(20),Px(RowY(3)+10)))!=3) throw new Exception("row hit");
            using(var img=new Bitmap(Width,Height))
            using(var g=Graphics.FromImage(img)) {
                OnPaint(new PaintEventArgs(g,ClientRectangle));
                img.Save(Path.Combine(folder,name+".png"));
            }
        }
        Console.WriteLine("Rendered panels, checked menu, hit targets and stale state");
    }
}
