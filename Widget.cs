using System;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Web.Script.Serialization;
using Microsoft.Win32;
using Timer = System.Windows.Forms.Timer;

class Settings
{
    public int X = int.MinValue, Y = int.MinValue;
    public bool Pinned=true, Open=false;
    public int Interval=5;
    public bool[] Visible={true,true,true,true,true,true};
    static string FileName { get { return Path.Combine(Quota.Local,"display.json"); } }
    public static Settings Load()
    {
        if (File.Exists(FileName)) {
            try {
                var s=new JavaScriptSerializer().Deserialize<Settings>(File.ReadAllText(FileName));
                if (s!=null && s.Visible!=null && s.Visible.Length==6 && s.Visible.Any(v=>v) && new[]{2,5,15,30}.Contains(s.Interval)) return s;
            } catch (ArgumentException) {} catch (InvalidOperationException) {}
        }
        return new Settings();
    }
    public void Save() { File.WriteAllText(FileName,new JavaScriptSerializer().Serialize(this)); }
}

class Source
{
    public Reading Value;
    public string Error;
    public DateTime Updated, Attempt;
    public bool Busy;
    public bool Stale { get { return Value!=null && (Error!=null || Value.Main.Reset<=DateTime.UtcNow); } }
}

partial class Widget : Form
{
    readonly Settings prefs;
    readonly Source[] rows=Enumerable.Range(0,6).Select(x=>new Source()).ToArray();
    readonly Timer timer=new Timer {Interval=15000};
    readonly NotifyIcon tray = new NotifyIcon();
    readonly ToolTip tips=new ToolTip {InitialDelay=300,ReshowDelay=80,AutoPopDelay=12000};
    readonly ContextMenuStrip menu=new ContextMenuStrip();
    readonly bool preview;
    const string StartupKey=@"Software\Microsoft\Windows\CurrentVersion\Run";
    float scale;
    int detail=-1, hover=-1;
    Point press, origin;
    bool dragging, held;
    DateTime lastTick;
    static EventWaitHandle wake;
    RegisteredWaitHandle listener;

    [STAThread]
    static void Main()
    {
        bool first;
        using (var mutex=new Mutex(true,@"Local\QuotaFloatApp",out first))
        using (wake=new EventWaitHandle(false, EventResetMode.AutoReset,@"Local\QuotaFloatWake")) {
            if (!first) { wake.Set(); return; }
            Directory.CreateDirectory(Quota.Local);
            ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using (var w=new Widget(false)) Application.Run(w);
        }
    }

    public Widget(bool sample)
    {
        preview=sample;
        prefs=preview ? new Settings() : Settings.Load();
        AutoScaleMode=AutoScaleMode.None;
        Text="额度悬浮窗";
        ShowInTaskbar=false;
        FormBorderStyle=FormBorderStyle.None;
        StartPosition=FormStartPosition.Manual;
        TopMost=prefs.Pinned;
        DoubleBuffered=true;
        BackColor=Color.White;
        using (var g=Graphics.FromHwnd(IntPtr.Zero)) scale=g.DpiX/96f;
        if (sample) { scale=1.5f; return; }
        tray.Icon=MakeIcon();
        tray.Text=Text;
        tray.MouseClick+=(s,e)=>{ if(e.Button==MouseButtons.Left) ToggleVisibility(); };
        tray.ContextMenuStrip=menu;
        menu.Opening+=(s,e)=>{ PopulateMenu(); e.Cancel=false; };
        ContextMenuStrip=menu;
        tray.Visible=true;
        var area=Screen.PrimaryScreen.WorkingArea;
        Location=prefs.X==int.MinValue ? new Point(area.Right-Px(330),area.Bottom-Px(64)) : new Point(prefs.X,prefs.Y);
        ResizePanel(false);
        Shown+=delegate {
            listener=ThreadPool.RegisterWaitForSingleObject(wake,(o,b)=>{
                if (IsHandleCreated && !IsDisposed) BeginInvoke((Action)Reveal);
            },null,-1,false);
            lastTick=DateTime.UtcNow;
            RefreshRows(true);
            timer.Start();
        };
        timer.Tick+=delegate {
            var now=DateTime.UtcNow;
            RefreshRows((now-lastTick).TotalMinutes>prefs.Interval);
            lastTick=now;
            Invalidate();
        };
    }

    void ToggleVisibility() { if(Visible) Hide(); else Reveal(); }
    void Reveal() { Show(); ResizePanel(false); Activate(); }
    void SavePosition() { prefs.X=Left; prefs.Y=Top; prefs.Save(); }
    int Px(float n) { return (int)Math.Round(n*scale); }
    int[] Active { get { return Enumerable.Range(0,6).Where(i=>prefs.Visible[i]).ToArray(); } }
    int[] Compact {
        get {
            var ok=Active.Where(i=>rows[i].Value!=null || (i<4 && rows[i].Error==null)).ToArray();
            return ok.Length==0?Active:ok;
        }
    }
    int Extra { get { return detail<0?0:(rows[detail].Value==null?1:rows[detail].Value.Limits.Count)*25+10; } }
    int RowY(int i) { return 48+Active.TakeWhile(x=>x!=i).Count()*45+(detail>=0 && detail<i?Extra:0); }
    int WidthDip { get { return prefs.Open?362:Compact.Length*68+42; } }
    int HeightDip { get { return prefs.Open?48+Active.Length*45+Extra+31:36; } }
    void ResizePanel(bool anchor)
    {
        var area=Screen.FromControl(this).WorkingArea;
        int w=Px(WidthDip), h=Px(HeightDip);
        int x=Left, y=Top;
        if(anchor && Left+Width/2>area.Left+area.Width/2) x+=Width-w;
        if(anchor && Top+Height/2>area.Top+area.Height/2) y+=Height-h;
        SetBounds(Math.Max(area.Left,Math.Min(area.Right-w,x)), Math.Max(area.Top,Math.Min(area.Bottom-h,y)),w,h);
        using (var path=Round(0,0,w,h,Px(prefs.Open?14:18))) {
            var old=Region; Region=new Region(path); if (old!=null) old.Dispose();
        }
        Invalidate();
    }

    void RefreshRows(bool force)
    {
        foreach (int i in Active) {
            var r=rows[i];
            var wait=i==4?Math.Max(30,prefs.Interval):prefs.Interval;
            bool expired=r.Value!=null && r.Value.Main.Reset<=DateTime.UtcNow && r.Attempt<r.Value.Main.Reset;
            if (force || expired || (DateTime.UtcNow-r.Attempt).TotalMinutes>=wait) UpdateRow(i,false);
        }
    }
    async void UpdateRow(int i, bool login)
    {
        var row=rows[i];
        if (row.Busy) return;
        row.Busy=true;
        row.Attempt=DateTime.UtcNow;
        Invalidate();
        try {
            row.Value=i==4?await CursorLogin.Query(login):await Task.Run(()=>Quota.Query(i));
            row.Updated=DateTime.UtcNow;
            row.Error=null;
        } catch (Unavailable ex) {
            row.Error=ex.Message;
        } catch (HttpRequestException) { row.Error="网络错误"; }
          catch (TaskCanceledException) { row.Error="请求超时"; }
          catch (InvalidDataException) { row.Error="额度未知"; }
          catch (IOException) { row.Error="读取失败"; }
          catch (Exception ex) { row.Error="查询失败"; System.Diagnostics.Debug.WriteLine(ex.GetType().Name); }
        row.Busy=false;
        if (IsDisposed) return;
        if (Width!=Px(WidthDip) || Height!=Px(HeightDip)) ResizePanel(true);
        Invalidate();
    }

    void TogglePanel()
    {
        prefs.Open=!prefs.Open; detail=-1; hover=-1;
        tips.RemoveAll();
        ResizePanel(true); SavePosition();
    }
    void TogglePin() { TopMost=prefs.Pinned=!prefs.Pinned; prefs.Save(); Invalidate(); }

    void PopulateMenu()
    {
        while(menu.Items.Count>0) menu.Items[0].Dispose();
        menu.Items.Add(Visible?"隐藏到托盘":"显示悬浮窗",null,(s,e)=>ToggleVisibility());
        menu.Items.Add(prefs.Open?"收起":"展开",null,(s,e)=>{Reveal();TogglePanel();});
        menu.Items.Add("立即刷新",null,(s,e)=>RefreshRows(true));
        var pin=new ToolStripMenuItem("始终置顶",null,(s,e)=>TogglePin()) {Checked=prefs.Pinned};
        menu.Items.Add(pin);
        var when=new ToolStripMenuItem("自动刷新");
        foreach (int n in new[]{2,5,15,30}) {
            when.DropDownItems.Add(new ToolStripMenuItem("每 "+n+" 分钟",null,(s,e)=>{ prefs.Interval=n; prefs.Save(); }){Checked=n==prefs.Interval});
        }
        menu.Items.Add(when);
        var show=new ToolStripMenuItem("显示账户");
        for(int j=0;j<6;j++) {
            int i=j;
            show.DropDownItems.Add(new ToolStripMenuItem(Quota.Names[i],null,(s,e)=>{
                prefs.Visible[i]=!prefs.Visible[i]; detail=-1; ResizePanel(true); SavePosition();
                if(prefs.Visible[i]) UpdateRow(i,false);
            }) {Checked=prefs.Visible[i],Enabled=!prefs.Visible[i] || Active.Length>1});
        }
        menu.Items.Add(show);
        using (var key=Registry.CurrentUser.OpenSubKey(StartupKey)) {
            bool auto=key!=null && (string)key.GetValue("QuotaFloat")=="\""+Application.ExecutablePath+"\"";
            menu.Items.Add(new ToolStripMenuItem("登录 Windows 时启动",null,(s,e)=>{
                using(var k=Registry.CurrentUser.CreateSubKey(StartupKey)) {
                    if(auto) k.DeleteValue("QuotaFloat",false);
                    else k.SetValue("QuotaFloat","\""+Application.ExecutablePath+"\"");
                }
            }) { Checked=auto });
        }
        if (File.Exists(CursorLogin.Flag)) menu.Items.Add("停止自动查询 Cursor",null,(s,e)=>{
            File.Delete(CursorLogin.Flag); rows[4]=new Source{ Error="连接账户" }; detail=-1; ResizePanel(true);
        });
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("退出",null,(s,e)=>Close());
    }

    int Hit(Point point)
    {
        float x=point.X/scale,y=point.Y/scale;
        if(!prefs.Open) {
            int cell=(int)((x-6)/68);
            return cell>=0 && cell<Compact.Length ? Compact[cell] : 9;
        }
        if(y<48) return x>=322?9:x>=288?8:x>=254?7:6;
        foreach(int i in Active) if(y>=RowY(i) && y<RowY(i)+45) return i;
        return 6;
    }
    static readonly string[] Hints={"打开 MiniMax Code 检查登录","在 agy 中检查 Google 登录","在 Kimi Code 中检查登录","在 Codex 中检查 ChatGPT 登录","点击在独立窗口连接 Cursor","请在 Claude Code 中重新登录"};
    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        if (held) {
            int dx=MousePosition.X-press.X, dy=MousePosition.Y-press.Y;
            if (dragging || Math.Abs(dx)+Math.Abs(dy)>Px(4)) {
                dragging=true;
                Location=new Point(origin.X+dx,origin.Y+dy);
            }
            return;
        }
        int id=Hit(e.Location);
        if (id==hover) return;
        hover=id;
        Cursor=id==6?Cursors.SizeAll:Cursors.Hand;
        string hint=id==7?"刷新额度":id==8?(prefs.Pinned?"取消置顶":"始终置顶"):id==9?(prefs.Open?"收起":"展开"):"拖动悬浮窗 · 右键设置";
        if(id<6) {
            var r=rows[id];
            hint=Quota.Names[id]+"  "+(r.Value==null?(r.Error??"正在查询"):r.Value.Main.Name+" "+r.Value.Main.Percent+" · "+r.Updated.ToLocalTime().ToString("HH:mm")+" 更新");
            if(r.Value!=null) hint+="\n"+String.Join("\n",r.Value.Limits.Select(t=>t.Name+"  "+t.Percent+(t.Reset.HasValue?"   "+t.Reset.Value.ToLocalTime().ToString("MM-dd HH:mm")+" 重置":"")));
            if(r.Error!=null) hint+="\n"+(r.Value!=null?"上次更新失败 · "+r.Error+"  ":"")+Hints[id];
            if(!prefs.Open) hint+="\n点击展开 · 拖动移动 · 右键设置";
        }
        tips.SetToolTip(this,hint); Invalidate();
    }
    protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hover=-1; Invalidate(); }
    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button!=MouseButtons.Left) return;
        tips.RemoveAll(); held=true; dragging=false; press=MousePosition; origin=Location;
    }
    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        if (!held || e.Button!=MouseButtons.Left) return;
        held=false;
        if(dragging) { ResizePanel(false); SavePosition(); return; }
        hover=-1;
        int id=Hit(e.Location);
        if(!prefs.Open || id==9) TogglePanel();
        else if(id==7) RefreshRows(true);
        else if(id==8) TogglePin();
        else if(id<6) {
            if(id==4 && rows[4].Error!=null) { UpdateRow(4,true); return; }
            detail=detail==id?-1:id;
            ResizePanel(true);
        }
    }
    protected override void Dispose(bool disposing)
    {
        if(disposing) {
            if(listener!=null) listener.Unregister(null);
            timer.Dispose(); tips.Dispose(); menu.Dispose();
            tray.Visible=false;
            if(tray.Icon!=null) tray.Icon.Dispose();
            tray.Dispose();
        }
        base.Dispose(disposing);
    }
}
