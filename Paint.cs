using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

partial class Widget
{
    static readonly Color Ink=Color.FromArgb(30,36,47), Gray=Color.FromArgb(103,112,125), Line=Color.FromArgb(229,233,239),
        Blue=Color.FromArgb(41,101,220), Red=Color.FromArgb(198,75,38), Muted=Color.FromArgb(244,246,250);

    static GraphicsPath Round(float x,float y,float w,float h,float rad)
    {
        var path=new GraphicsPath();
        float d=Math.Min(Math.Min(w,h),rad*2);
        path.AddArc(x,y,d,d,180,90); path.AddArc(x+w-d,y,d,d,270,90);
        path.AddArc(x+w-d,y+h-d,d,d,0,90); path.AddArc(x,y+h-d,d,d,90,90);
        path.CloseFigure(); return path;
    }
    static void Box(Graphics g,Color color,float x,float y,float w,float h,float radius)
    {
        if(w<=0) return;
        using(var p=Round(x,y,w,h,radius))
        using(var b=new SolidBrush(color)) g.FillPath(b,p);
    }
    static void LabelAt(Graphics g,string text,float x,float y,float width,float size,Color color,bool bold=false,bool end=false)
    {
        using(var f=new Font("Microsoft YaHei UI",size,bold?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel))
        using(var b=new SolidBrush(color))
        using(var fmt=new StringFormat(StringFormat.GenericTypographic)) {
            fmt.LineAlignment=StringAlignment.Center;
            fmt.Alignment=end?StringAlignment.Far:StringAlignment.Near;
            fmt.FormatFlags|=StringFormatFlags.NoWrap;
            fmt.Trimming=StringTrimming.EllipsisCharacter;
            g.DrawString(text,f,b,new RectangleF(x,y-13,width,26),fmt);
        }
    }

    [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr handle);
    static Icon MakeIcon()
    {
        using(var img=new Bitmap(32,32))
        using(var g=Graphics.FromImage(img)) {
            g.SmoothingMode=SmoothingMode.AntiAlias;
            Box(g,Blue,0,0,32,32,9);
            using(var p=new Pen(Color.White,3.5f)) {
                p.StartCap=p.EndCap=LineCap.Round;
                g.DrawArc(p,6,6,20,20,135,270);
                g.DrawLine(p,16,17,21,12);
            }
            var h=img.GetHicon();
            try { using(var i=Icon.FromHandle(h)) return (Icon)i.Clone(); }
            finally { DestroyIcon(h); }
        }
    }
    static void Mark(Graphics g,int provider,float x,float y,float size)
    {
        var state=g.Save();
        g.TranslateTransform(x,y); g.ScaleTransform(size/24,size/24);
        using(var p=new Pen(Ink,2f)) {
            p.StartCap=p.EndCap=LineCap.Round; p.LineJoin=LineJoin.Round;
            switch(provider) {
            case 0:
                var heights=new[]{3,10,16,8,19,11,5};
                for(int j=0;j<7;j++) {
                    p.Color=Color.FromArgb(244,47+j*9,113-j*8);
                    g.DrawLine(p,2+j*3.3f,12-heights[j]/2f,2+j*3.3f,12+heights[j]/2f);
                }
                break;
            case 1:
                using(var gradient=new LinearGradientBrush(new PointF(10,3),new PointF(15,19),Color.Crimson,Color.DodgerBlue)) {
                    gradient.InterpolationColors=new ColorBlend {Colors=new[]{Color.OrangeRed,Color.MediumSeaGreen,Color.RoyalBlue,Color.DodgerBlue},Positions=new[]{0f,.22f,.55f,1f}};
                    using(var path=new GraphicsPath()) {
                        path.AddBezier(1,21,6,15,7,2,12,2);
                        path.AddBezier(12,2,17,2,18,15,23,21);
                        path.AddBezier(23,21,18,22,16,13,12,13);
                        path.AddBezier(12,13,8,13,6,22,1,21);
                        g.FillPath(gradient,path);
                    }
                }
                break;
            case 2:
                Box(g,Color.FromArgb(21,22,26),1,1,22,22,6);
                p.Color=Color.White; p.Width=2.7f;
                g.DrawLine(p,7,6,7,18); g.DrawLine(p,7,13,16,7); g.DrawLine(p,9,12,16,18);
                g.FillEllipse(Brushes.DeepSkyBlue,16,4,4,4); break;
            case 3:
                p.Width=1.5f; p.Color=Color.FromArgb(44,52,60);
                g.TranslateTransform(12,12);
                for(int j=0;j<6;j++) {
                    g.DrawLine(p,-4,2.3f,-4,-5.2f);
                    g.DrawArc(p,-4,-10.4f,10.4f,10.4f,180,153);
                    g.RotateTransform(60);
                }
                break;
            case 4:
                Box(g,Ink,1,1,22,22,5);
                g.FillPolygon(Brushes.White,new[]{new PointF(4,7),new PointF(12,3.5f),new PointF(20,7),new PointF(12,12)});
                g.FillPolygon(Brushes.LightGray,new[]{new PointF(4,7),new PointF(12,12),new PointF(12,21),new PointF(4,16)});
                g.FillPolygon(Brushes.White,new[]{new PointF(12,21),new PointF(20,7),new PointF(20,16)});
                break;
            case 5:
                p.Color=Color.FromArgb(211,108,77); p.Width=1.8f;
                g.TranslateTransform(12,12);
                for(int j=0;j<13;j++) { g.DrawLine(p,0,0,j%2,10-j%3);g.RotateTransform(360f/13); }
                break;
            }
        }
        g.Restore(state);
    }

    static Color Tone(Source r) { return r.Stale?Gray:r.Value.Main.Left<=20?Red:Ink; }
    static void Chevron(Graphics g, float x,float y,bool up,Color color)
    {
        using(var p=new Pen(color,1.5f)) {
            int d=up?-1:1;
            g.DrawLines(p,new[]{new PointF(x-4,y-d*2),new PointF(x,y+d*2),new PointF(x+4,y-d*2)});
        }
    }
    void CompactView(Graphics g)
    {
        int x=6;
        foreach(int i in Compact) {
            var r=rows[i];
            if(hover==i) Box(g,Muted,x,4,67,28,12);
            Mark(g,i,x+5,9,18);
            LabelAt(g,r.Value!=null?r.Value.Main.Percent:r.Busy?"···":"—",x+26,17.5f,42,12.4f,r.Value==null?Gray:Tone(r),true);
            if(r.Stale) g.FillEllipse(Brushes.DarkOrange,x+18,23,5,5);
            x+=68;
        }
        using(var p=new Pen(Line,1)) g.DrawLine(p,x+1,10,x+1,26);
        Chevron(g,x+17,18,true,hover==9?Blue:Gray);
    }
    void Header(Graphics g)
    {
        LabelAt(g,"剩余额度",17,23,78,16,Ink,true);
        DateTime last=rows.Max(r=>r.Updated);
        string status=rows.Any(r=>r.Busy)?"刷新中…":last==DateTime.MinValue?"暂无数据":last.ToLocalTime().ToString("HH:mm")+" 更新";
        LabelAt(g,status,95,24,130,11.5f,Gray);
        if(hover>=7) Box(g,Muted,257+34*(hover-7),10,27,27,8);
        using(var p=new Pen(hover==7?Blue:Gray,1.45f)) {
            p.StartCap=p.EndCap=LineCap.Round;
            g.DrawArc(p,264,17,13,13,20,292);
            g.DrawLine(p,275.5f,15.5f,275.5f,19.5f); g.DrawLine(p,271.5f,19.5f,275.5f,19.5f);
            var state=g.Save();
            g.TranslateTransform(304,23); g.RotateTransform(35);
            p.Color=prefs.Pinned||hover==8?Blue:Gray;
            var pin=new[]{new Point(-4,-6),new Point(4,-6),new Point(3,0),new Point(5,2),new Point(-5,2),new Point(-3,0)};
            if(prefs.Pinned) using(var b=new SolidBrush(Blue)) g.FillPolygon(b,pin);
            g.DrawPolygon(p,pin); g.DrawLine(p,0,2,0,8); g.Restore(state);
            p.Color=Line; p.Width=1; g.DrawLine(p,0,47,WidthDip,47);
        }
        Chevron(g,338,24,false,hover==9?Blue:Gray);
    }
    void Panel(Graphics g)
    {
        Header(g);
        foreach(int i in Active) {
            var r=rows[i];
            int y=RowY(i), mid=y+22;
            if(hover==i || detail==i) Box(g,Muted,8,y+2,346,41,8);
            Mark(g,i,17,mid-10,20);
            LabelAt(g,Quota.Names[i],46,mid,101,13.2f,Ink,true);
            if (r.Value!=null) {
                var main=r.Value.Main;
                if (r.Value.Plan!="" && i!=1) LabelAt(g,r.Value.Plan,94,mid,58,11,Gray);
                string time=r.Stale?"待更新":main.Countdown(DateTime.UtcNow);
                LabelAt(g,time,151,mid,86,11.7f,r.Stale?Red:Gray,false,true);
                Box(g,Line,248,mid-2.5f,36,5,3);
                Box(g,r.Stale?Gray:main.Left<=20?Red:Color.FromArgb(83,126,216),248,mid-2.5f,(float)(36*main.Left/100),5,3);
                LabelAt(g,main.Percent,288,mid,45,13,Tone(r),true,true);
            } else {
                LabelAt(g,r.Busy?"正在查询…":r.Error??"待刷新",147,mid,185,12,i==4?Blue:Gray,false,true);
            }
            if (r.Busy) g.FillEllipse(Brushes.CornflowerBlue,340,mid-2,4,4);
            if(detail==i) {
                int dy=y+59;
                if (r.Value==null) LabelAt(g,Hints[i],46,dy,300,12,Gray);
                else foreach(var limit in r.Value.Limits) {
                    LabelAt(g,i==1?"Gemini · "+limit.Name:limit.Name,46,dy,121,11.5f,Gray);
                    LabelAt(g,limit.Percent,164,dy,48,12,Ink,true,true);
                    LabelAt(g,limit.Reset.HasValue?limit.Reset.Value.ToLocalTime().ToString("MM-dd HH:mm")+" 重置":"未提供时间",214,dy,119,11.5f,Gray,false,true);
                    dy+=25;
                }
            }
        }
        int foot=HeightDip-31;
        using(var pen=new Pen(Line,1)) g.DrawLine(pen,0,foot,WidthDip,foot);
        LabelAt(g,"每 "+prefs.Interval+" 分钟刷新",17,foot+15,150,11,Gray);
        LabelAt(g,"单击看明细   ·   右键设置",160,foot+15,184,11,Gray,false,true);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g=e.Graphics;
        g.Clear(Color.White);
        g.SmoothingMode=SmoothingMode.AntiAlias;
        g.TextRenderingHint=TextRenderingHint.ClearTypeGridFit;
        g.ScaleTransform(scale,scale);
        if (prefs.Open) Panel(g); else CompactView(g);
        using(var path=Round(.6f,.6f,WidthDip-1.2f,HeightDip-1.2f,prefs.Open?14:18))
        using(var p=new Pen(Color.FromArgb(209,215,225),1.2f)) g.DrawPath(p,path);
    }
}
