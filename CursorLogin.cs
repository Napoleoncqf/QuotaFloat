using System;
using System.IO;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

// Only the Cursor page owns its session. The widget receives quota fields alone.
sealed class CursorLogin : Form
{
    readonly WebView2 browser = new WebView2 { Dock=DockStyle.Fill };
    readonly TaskCompletionSource<Reading> answer = new TaskCompletionSource<Reading>(TaskCreationOptions.RunContinuationsAsynchronously);
    readonly Timer deadline = new Timer();
    readonly bool interactive;
    public static string Flag { get { return Path.Combine(Quota.Local,"cursor.enabled"); } }

    CursorLogin(bool show)
    {
        interactive=show;
        Text="连接 Cursor · 登录完成后自动返回";
        StartPosition=FormStartPosition.CenterScreen;
        Width=940; Height=730;
        Controls.Add(browser);
        FormClosed += delegate { answer.TrySetException(new Unavailable("未连接")); };
        deadline.Interval=show?240000:30000;
        deadline.Tick += delegate { answer.TrySetException(new Unavailable("连接超时")); };
    }

    public static async Task<Reading> Query(bool show)
    {
        if (!show && !File.Exists(Flag)) throw new Unavailable("连接账户");
        using (var dialog = new CursorLogin(show)) {
            if (show) dialog.Show();
            else { dialog.CreateControl(); var handle = dialog.Handle; }
            dialog.deadline.Start();
            try {
                var env=await CoreWebView2Environment.CreateAsync(null,Path.Combine(Quota.Local,"CursorWeb"));
                if (dialog.IsDisposed) throw new Unavailable("未连接");
                await dialog.browser.EnsureCoreWebView2Async(env);
                var core=dialog.browser.CoreWebView2;
                core.Settings.IsPasswordAutosaveEnabled=false;
                core.Settings.IsGeneralAutofillEnabled=false;
                core.WebMessageReceived+=dialog.MessageReceived;
                core.NavigationCompleted+=dialog.Loaded;
                core.SourceChanged+=delegate { dialog.CheckPage(); };
                core.Navigate("https://cursor.com/dashboard");
                var data=await dialog.answer.Task;
                if (show) File.WriteAllText(Flag,"enabled");
                return data;
            } finally { dialog.deadline.Dispose(); }
        }
    }

    void Loaded(object sender, CoreWebView2NavigationCompletedEventArgs e)
    {
        if (!e.IsSuccess && e.WebErrorStatus!=CoreWebView2WebErrorStatus.OperationCanceled)
            answer.TrySetException(new Unavailable("网页连接失败"));
        else CheckPage();
    }

    static bool IsDashboard(string address)
    {
        Uri url;
        return Uri.TryCreate(address,UriKind.Absolute,out url) && url.GetLeftPart(UriPartial.Authority)=="https://cursor.com" && url.AbsolutePath.StartsWith("/dashboard");
    }
    void MessageReceived(object sender,CoreWebView2WebMessageReceivedEventArgs e)
    {
        if(!IsDashboard(e.Source) || answer.Task.IsCompleted) return;
        try {
            var data=Quota.Parse(e.WebMessageAsJson);
            if(data==null || !data.ContainsKey("quotaFloat")) return;
            if (data.ContainsKey("status")) {
                if (!interactive) answer.TrySetException(new Unavailable("需重新连接"));
                return;
            }
            answer.TrySetResult(Quota.CursorUsage(data));
        } catch (Exception) { answer.TrySetException(new Unavailable("无法解析额度")); }
    }

    async void CheckPage()
    {
        if (answer.Task.IsCompleted || browser.CoreWebView2==null) return;
        Uri url;
        if (!Uri.TryCreate(browser.CoreWebView2.Source,UriKind.Absolute,out url)) return;
        if (!IsDashboard(url.AbsoluteUri)) {
            if (!interactive && url.Scheme=="https") answer.TrySetException(new Unavailable("需重新连接"));
            return;
        }
        try {
            await browser.CoreWebView2.ExecuteScriptAsync(@"(async()=>{
                if(location.origin!=='https://cursor.com'||document.readyState==='loading'||window.quotaFloatPending) return;
                window.quotaFloatPending=true;
                const send=data=>window.chrome.webview.postMessage({quotaFloat:true,...data});
                try {
                    const summary=await fetch('/api/usage-summary',{redirect:'error'});
                    if(!summary.ok) return send({status:summary.status});
                    const {membershipType,billingCycleEnd,individualUsage}=await summary.json();
                    const plan=individualUsage?.plan;
                    if(!plan?.totalPercentUsed || membershipType?.startsWith('unified_')) {
                        const period=await fetch('/api/dashboard/get-current-period-usage',
                          {method:'POST',headers:{'Content-Type':'application/json'},body:'{}',redirect:'error'})
                          .then(r=>r.ok?r.json():null).catch(()=>null);
                        if(period?.planUsage && period.billingCycleEnd)
                            return send({membershipType,billingCycleEnd:period.billingCycleEnd,individualUsage:{plan:period.planUsage}});
                    }
                    send({membershipType,billingCycleEnd,individualUsage:{plan,overall:individualUsage?.overall}});
                } catch {send({status:0});}
                finally {window.quotaFloatPending=false;}
            })()");
        } catch (Exception) { answer.TrySetException(new Unavailable("无法解析额度")); }
    }
}
