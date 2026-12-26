using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace Dotster {
    public static class Palette {
        public static readonly Color Bg=Color.FromArgb(25,27,34), Surface=Color.FromArgb(40,42,52),
            Border=Color.FromArgb(53,56,70), Ink=Color.FromArgb(237,236,245),
            Grey=Color.FromArgb(169,171,187), Accent=Color.FromArgb(162,122,213),
            Wire=Color.FromArgb(246,164,92), Wait=Color.FromArgb(110,174,230), Review=Color.FromArgb(111,204,186),
            Red=Color.FromArgb(231,112,122), Weak=Color.FromArgb(56,58,68);
        public static Color Edge(string status) {
            switch(status) {
                case "running":return Wire;case "review":return Review;
                case "failed":return Red;case "unknown":return Grey;case "complete":return Review;
                default:return Wait;
            }
        }
        public static Color Blend(Color a,Color b,float t) {
            return Color.FromArgb((int)(a.R+(b.R-a.R)*t),(int)(a.G+(b.G-a.G)*t),(int)(a.B+(b.B-a.B)*t));
        }
    }

    public sealed class StageCanvas : Control {
        private class Hit {
            public RectangleF Box;
            public Action Action;
            public Hit(RectangleF r,Action a){Box=r;Action=a;}
        }
        private sealed class CardPos {
            public TaskRecord Task;
            public RectangleF Box;
            public bool Right;
            public CardPos(TaskRecord t,RectangleF box,bool right){Task=t;Box=box;Right=right;}
        }
        private readonly StudioWindow owner;
        private readonly List<Hit> hits=new List<Hit>();
        private State state=new State();
        private string error;
        private float leftScroll,rightScroll,historyScroll,dpi=1,leftMax,rightMax,historyMax;
        private bool mini;
        private readonly Font fs10=new Font("Segoe UI",10,FontStyle.Regular,GraphicsUnit.Pixel),
            fs11=new Font("Segoe UI",11,FontStyle.Regular,GraphicsUnit.Pixel),
            fs11b=new Font("Segoe UI Semibold",11,FontStyle.Bold,GraphicsUnit.Pixel),
            fs13=new Font("Segoe UI Semibold",13,FontStyle.Bold,GraphicsUnit.Pixel),
            fs15=new Font("Segoe UI Semibold",15,FontStyle.Bold,GraphicsUnit.Pixel),
            fs18=new Font("Segoe UI Semibold",18,FontStyle.Bold,GraphicsUnit.Pixel),
            fs22=new Font("Segoe UI Semibold",22,FontStyle.Bold,GraphicsUnit.Pixel);

        public StageCanvas(StudioWindow host) {
            owner=host;
            DoubleBuffered=true; ResizeRedraw=true; TabStop=true;
            SetStyle(ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.UserPaint|ControlStyles.ResizeRedraw,true);
            BackColor=Palette.Bg; ForeColor=Palette.Ink;
            AccessibleName="Панель Dotster. Ввод переключает мини-режим. F5 обновляет.";
        }
        public void SetState(State s,string message){state=s??new State();error=message;Invalidate();}
        public void SetMini(bool value){mini=value;leftScroll=rightScroll=historyScroll=0;Invalidate();}
        protected override void OnPaintBackground(PaintEventArgs e) { }
        private static RectangleF R(float x,float y,float w,float h){return new RectangleF(x,y,Math.Max(0,w),Math.Max(0,h));}
        private static GraphicsPath RoundRect(RectangleF r,float radius) {
            float d=Math.Min(radius*2,Math.Min(r.Width,r.Height));GraphicsPath p=new GraphicsPath();
            if(d<=0){p.AddRectangle(r);return p;}
            p.AddArc(r.X,r.Y,d,d,180,90);p.AddArc(r.Right-d,r.Y,d,d,270,90);
            p.AddArc(r.Right-d,r.Bottom-d,d,d,0,90);p.AddArc(r.X,r.Bottom-d,d,d,90,90);p.CloseFigure();return p;
        }
        private static void Fill(Graphics g,RectangleF r,Color color,float radius=0) {
            using(SolidBrush b=new SolidBrush(color)) {
                if(radius>0){using(GraphicsPath p=RoundRect(r,radius)){g.FillPath(b,p);}}else g.FillRectangle(b,r);
            }
        }
        private static void Stroke(Graphics g,RectangleF r,Color color,float radius=8) {
            using(Pen p=new Pen(color,1)) using(GraphicsPath path=RoundRect(r,radius)) g.DrawPath(p,path);
        }
        private static void Text(Graphics g,string value,Font font,Color color,RectangleF area,bool center=false,bool wrap=false) {
            if(String.IsNullOrEmpty(value)||area.Width<=0||area.Height<=0)return;
            using(Brush brush=new SolidBrush(color)) using(StringFormat f=new StringFormat(StringFormat.GenericDefault)) {
                f.Alignment=center?StringAlignment.Center:StringAlignment.Near;f.LineAlignment=StringAlignment.Near;
                f.Trimming=StringTrimming.EllipsisCharacter;
                f.FormatFlags=StringFormatFlags.LineLimit|(wrap?(StringFormatFlags)0:StringFormatFlags.NoWrap);
                g.DrawString(value,font,brush,area,f);
            }
        }
        private static string Percent(TaskRecord t){return t.progress.HasValue?t.progress.Value+"%":"";}
        private static PointF Lerp(PointF a,PointF b,float t){return new PointF(a.X+(b.X-a.X)*t,a.Y+(b.Y-a.Y)*t);}
        private static GraphicsPath Hex(RectangleF r) {
            PointF[] v=new PointF[6];
            for(int i=0;i<6;i++) {
                double a=(i*60-90)*Math.PI/180;
                v[i]=new PointF(r.X+r.Width*(0.5f+(float)Math.Cos(a)*0.55f),r.Y+r.Height*(0.5f+(float)Math.Sin(a)*0.50f));
            }
            GraphicsPath p=new GraphicsPath();
            for(int i=0;i<6;i++) {
                PointF before=Lerp(v[i],v[(i+5)%6],0.23f),after=Lerp(v[i],v[(i+1)%6],0.23f);
                if(i==0)p.StartFigure();
                else p.AddLine(p.GetLastPoint(),before);
                p.AddBezier(before,Lerp(before,v[i],0.75f),Lerp(after,v[i],0.75f),after);
            }
            p.CloseFigure();return p;
        }
        private void Avatar(Graphics g,RectangleF box) {
            using(SolidBrush b=new SolidBrush(Palette.Accent)) using(GraphicsPath p=Hex(box)) g.FillPath(b,p);
            float eyeW=box.Width*0.095f,eyeH=box.Height*0.155f,eyeY=box.Y+box.Height*0.445f;
            Fill(g,R(box.X+box.Width*0.34f,eyeY,eyeW,eyeH),Palette.Bg,eyeW/2);
            Fill(g,R(box.X+box.Width*0.565f,eyeY,eyeW,eyeH),Palette.Bg,eyeW/2);
            hits.Add(new Hit(box,delegate(){owner.ToggleMini();}));
        }
        private void Stars(Graphics g,float w,float h) {
            using(SolidBrush a=new SolidBrush(Color.FromArgb(42,255,255,255))) using(SolidBrush b=new SolidBrush(Color.FromArgb(18,255,255,255))) {
                for(int i=0;i<102;i++){
                    float x=((i*73+19)%997)/997f*w,y=((i*137+71)%991)/991f*h,s=i%11==0?1.5f:0.9f;
                    g.FillEllipse(i%11==0?a:b,x,y,s,s);
                }
            }
        }
        private void Card(Graphics g,CardPos c,RectangleF clip) {
            TaskRecord t=c.Task;RectangleF b=c.Box;Color edge=Palette.Edge(t.status);
            Fill(g,b,t.status=="review"?Palette.Bg:Palette.Surface,13);
            Stroke(g,b,Palette.Blend(Palette.Surface,edge,t.status=="review"?0.85f:0.28f),13);
            string pct=Percent(t);
            Text(g,Commands.Label(t.status).ToUpperInvariant(),fs10,edge,R(b.X+12,b.Y+10,b.Width-(pct.Length>0?68:22),15));
            if(pct.Length>0){SizeF p=g.MeasureString(pct,fs18); Text(g,pct,fs18,Palette.Ink,R(b.Right-p.Width-12,b.Y+8,p.Width+6,25));}
            Text(g,t.title,fs15,Palette.Ink,R(b.X+12,b.Y+31,b.Width-24,37),false,true);
            Text(g,t.detail,fs11,Palette.Grey,R(b.X+12,b.Y+70,b.Width-24,29),false,true);
            if(t.progress.HasValue){
                Fill(g,R(b.X+12,b.Bottom-17,b.Width-24,3),Palette.Weak,1.5f);
                if(t.progress.Value>0)Fill(g,R(b.X+12,b.Bottom-17,(b.Width-24)*t.progress.Value/100f,3),edge,1.5f);
            }
            string info=t.tool??"";
            if(t.etaSeconds.HasValue&&t.status=="running"){
                if(info.Length>0)info+="  ·  ";
                info+="≈ "+Math.Max(1,(int)Math.Ceiling(t.etaSeconds.Value/60.0))+" мин";
            }
            Text(g,info,fs10,Palette.Grey,R(b.X+12,b.Bottom-31,b.Width-24,14));
            RectangleF hit=RectangleF.Intersect(clip,b);if(hit.Width>0&&hit.Height>0)hits.Add(new Hit(hit,delegate(){owner.ShowTask(t.id);}));
        }
        private List<CardPos> Layout(List<TaskRecord> list,RectangleF clip,float scroll,bool right) {
            List<CardPos> result=new List<CardPos>();
            for(int i=0;i<list.Count;i++) {
                RectangleF r=R(clip.X,clip.Y+i*144-scroll,clip.Width,134);
                if(r.Bottom>clip.Y && r.Y<clip.Bottom)result.Add(new CardPos(list[i],r,right));
            }
            return result;
        }
        private void Wire(Graphics g,RectangleF avatar,CardPos item,RectangleF clip) {
            float ey=Math.Max(clip.Y+3,Math.Min(clip.Bottom-3,item.Box.Y+item.Box.Height/2));
            float ax=item.Right?avatar.Right:avatar.Left, ay=avatar.Y+avatar.Height/2;
            float ex=item.Right?item.Box.Left:item.Box.Right,mid=(ax+ex)/2;
            Color color=item.Right?Palette.Wire:Palette.Wait;
            using(Pen pen=new Pen(Palette.Blend(Palette.Bg,color,item.Right ? .80f : .55f),item.Right?1.8f:1.2f)){
                pen.StartCap=LineCap.Round;pen.EndCap=LineCap.Round;
                if(!item.Right)pen.DashStyle=DashStyle.Dash;
                g.DrawBezier(pen,new PointF(ax,ay),new PointF(mid,ay),new PointF(mid,ey),new PointF(ex,ey));
            }
            using(Brush b=new SolidBrush(color))g.FillEllipse(b,ex-2.5f,ey-2.5f,5,5);
        }
        private void PaintMini(Graphics g,float w,float h,List<TaskRecord> current) {
            RectangleF a=R((w-105)/2,27,105,105);Avatar(g,a);
            string label=current.Count==0?"В ожидании":current.Count==1?(current[0].status=="running"?"В работе":Commands.Label(current[0].status)):"Задач: "+current.Count;
            Text(g,label,fs13,Palette.Ink,R(10,144,w-20,20),true);
            for(int i=0;i<Math.Min(2,current.Count);i++) {
                TaskRecord t=current[i];string s=t.title+(t.progress.HasValue?"  ·  "+Percent(t):"");
                Text(g,s,fs11,Palette.Grey,R(10,168+i*18,w-20,18),true);
            }
            if(error!=null)Text(g,"База недоступна · F5",fs10,Palette.Wire,R(10,h-20,w-20,16),true);
        }
        protected override void OnPaint(PaintEventArgs e) {
            Graphics g=e.Graphics;dpi=Math.Max(1,g.DpiX/96f);g.ScaleTransform(dpi,dpi);
            g.SmoothingMode=SmoothingMode.AntiAlias;g.TextRenderingHint=TextRenderingHint.AntiAliasGridFit;
            float w=ClientSize.Width/dpi,h=ClientSize.Height/dpi;g.Clear(Palette.Bg);hits.Clear();Stars(g,w,h);
            List<TaskRecord> sorted=Commands.Sorted(state);
            List<TaskRecord> active=sorted.Where(t=>!Commands.Done(t)&&t.status!="deferred").ToList();
            List<TaskRecord> done=sorted.Where(Commands.Done).Take(5).ToList();
            if(mini){PaintMini(g,w,h,active);return;}
            float bodyTop=28;
            if(error!=null){
                Text(g,"База: "+error,fs11,Palette.Wire,R(16,8,w-32,19));bodyTop=45;
            }
            float bodyBottom=Math.Max(bodyTop+80,h-89);
            float size=Math.Max(84,Math.Min(152,Math.Min(w*0.19f,(bodyBottom-bodyTop)*0.40f)));
            float centerY=(bodyTop+bodyBottom)/2-12, ax=(w-size)/2;
            RectangleF avatar=R(ax,centerY-size/2,size,size);
            float cw=Math.Max(130,ax-45-18);
            RectangleF l=R(16,bodyTop+22,cw,Math.Max(30,bodyBottom-bodyTop-22)), r=R(w-cw-16,bodyTop+22,cw,Math.Max(30,bodyBottom-bodyTop-22));
            List<TaskRecord> waiting=active.Where(t=>t.status!="running").ToList(),running=active.Where(t=>t.status=="running").ToList();
            leftMax=Math.Max(0,waiting.Count*144-10-l.Height);rightMax=Math.Max(0,running.Count*144-10-r.Height);
            leftScroll=Math.Max(0,Math.Min(leftMax,leftScroll));rightScroll=Math.Max(0,Math.Min(rightMax,rightScroll));
            List<CardPos> left=Layout(waiting,l,leftScroll,false),right=Layout(running,r,rightScroll,true);
            if(waiting.Count>0) Text(g,"ОЖИДАНИЕ · "+waiting.Count,fs10,Palette.Grey,R(l.X,bodyTop,l.Width,19));
            if(running.Count>0) Text(g,"В РАБОТЕ · "+running.Count,fs10,Palette.Grey,R(r.X,bodyTop,r.Width,19));
            foreach(CardPos c in left) Wire(g,avatar,c,l);
            foreach(CardPos c in right) Wire(g,avatar,c,r);
            GraphicsState mark=g.Save();g.SetClip(l);foreach(CardPos c in left)Card(g,c,l);g.Restore(mark);
            mark=g.Save();g.SetClip(r);foreach(CardPos c in right)Card(g,c,r);g.Restore(mark);
            Avatar(g,avatar);
            string caption=active.Count==0?"В ожидании":active.Count>1?"Задач: "+active.Count:(active[0].status=="running"?"В работе":Commands.Label(active[0].status));
            Text(g,caption,fs13,Palette.Ink,R(ax-30,avatar.Bottom+14,size+60,22),true);
            Text(g,"Статусы из локальной базы",fs10,Palette.Grey,R(ax-45,avatar.Bottom+37,size+90,22),true);
            if(leftMax>0)Text(g,"↕",fs13,Palette.Grey,R(l.Right-14,bodyTop,15,20));
            if(rightMax>0)Text(g,"↕",fs13,Palette.Grey,R(r.Right-14,bodyTop,15,20));
            Fill(g,R(0,h-82,w,82),Palette.Bg);Fill(g,R(16,h-83,w-32,1),Palette.Border);
            Text(g,"ГОТОВО",fs11b,Palette.Grey,R(16,h-71,105,20));
            Text(g,"История",fs11,Palette.Grey,R(w-73,h-71,61,20));
            hits.Add(new Hit(R(w-87,h-78,76,27),delegate(){owner.ShowHistory();}));
            RectangleF hist=R(16,h-43,w-32,34);
            historyMax=Math.Max(0,done.Count*202-hist.Width);historyScroll=Math.Max(0,Math.Min(historyMax,historyScroll));
            if(done.Count==0)Text(g,"Пока нет завершённых задач",fs11,Palette.Grey,R(16,h-39,w-32,26));
            else{
                mark=g.Save();g.SetClip(hist);
                for(int i=0;i<done.Count;i++){
                    TaskRecord t=done[i];RectangleF box=R(hist.X+i*202-historyScroll,h-43,194,30);
                    Fill(g,box,Palette.Surface,8);Text(g,t.status=="complete"?"✓":"×",fs13,Palette.Edge(t.status),R(box.X+9,box.Y+7,17,18));
                    Text(g,t.title,fs11,Palette.Ink,R(box.X+27,box.Y+8,t.status=="complete"?117:158,16));
                    if(t.status=="complete")Text(g,"100%",fs10,Palette.Grey,R(box.Right-40,box.Y+8,37,16));
                    RectangleF hit=RectangleF.Intersect(hist,box); if(hit.Width>0)hits.Add(new Hit(hit,delegate(){owner.ShowTask(t.id);}));
                }
                g.Restore(mark);
            }
        }
        protected override void OnMouseDown(MouseEventArgs e) {
            Focus();if(e.Button!=MouseButtons.Left)return;
            PointF p=new PointF(e.X/dpi,e.Y/dpi);
            for(int i=hits.Count-1;i>=0;i--)if(hits[i].Box.Contains(p)){Action a=hits[i].Action;a();return;}
        }
        protected override void OnMouseMove(MouseEventArgs e) {
            PointF p=new PointF(e.X/dpi,e.Y/dpi);Cursor=hits.Any(z=>z.Box.Contains(p))?Cursors.Hand:Cursors.Default;
        }
        protected override void OnMouseWheel(MouseEventArgs e) {
            float x=e.X/dpi,y=e.Y/dpi,w=ClientSize.Width/dpi,h=ClientSize.Height/dpi;float delta=e.Delta/120f;
            if(y>=h-82)historyScroll=Math.Max(0,Math.Min(historyMax,historyScroll-delta*130));
            else if(x<w/2)leftScroll=Math.Max(0,Math.Min(leftMax,leftScroll-delta*100));
            else rightScroll=Math.Max(0,Math.Min(rightMax,rightScroll-delta*100));
            Invalidate();
        }
        protected override bool IsInputKey(Keys keyData) { return keyData==Keys.Enter || keyData==Keys.Space || base.IsInputKey(keyData); }
        protected override void OnKeyDown(KeyEventArgs e) {
            if(e.KeyCode==Keys.Enter||e.KeyCode==Keys.Space){owner.ToggleMini();e.Handled=true;}
            else if(e.KeyCode==Keys.F5){owner.Reload();e.Handled=true;}
            base.OnKeyDown(e);
        }
        protected override void Dispose(bool disposing) {
            if(disposing){fs10.Dispose();fs11.Dispose();fs11b.Dispose();fs13.Dispose();fs15.Dispose();fs18.Dispose();fs22.Dispose();}
            base.Dispose(disposing);
        }
    }

    public sealed class StudioWindow : Form {
        private Store store; private State current=new State();
        private FileSystemWatcher watcher;
        private readonly System.Windows.Forms.Timer debounce;
        private readonly StageCanvas stage;
        private readonly Panel bar;
        private bool mini;
        private Size previous;
        public StudioWindow(){
            Text="Dotster";StartPosition=FormStartPosition.CenterScreen;
            Size=new Size(918,640);MinimumSize=new Size(660,445);
            AutoScaleMode=AutoScaleMode.Dpi;BackColor=Palette.Bg;ForeColor=Palette.Ink;KeyPreview=true;
            try{Icon=System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath);}catch{}
            stage=new StageCanvas(this);stage.Dock=DockStyle.Fill;
            bar=new Panel{Dock=DockStyle.Top,Height=46,BackColor=Palette.Surface};
            FlowLayoutPanel actions=new FlowLayoutPanel{Dock=DockStyle.Right,Width=330,FlowDirection=FlowDirection.RightToLeft,WrapContents=false,Padding=new Padding(8,7,5,5)};
            actions.Controls.Add(Button("↻",42,delegate(){Reload();}));
            actions.Controls.Add(Button("История",84,delegate(){ShowHistory();}));
            actions.Controls.Add(Button("Отложено",90,delegate(){ShowDeferred();}));
            actions.Controls.Add(Button("Проекты",84,delegate(){ShowProjects();}));
            bar.Controls.Add(actions);
            Label name=new Label{Text="◈  Dotster",AutoSize=true,Location=new Point(16,14),ForeColor=Palette.Ink,Font=new Font("Segoe UI Semibold",12,FontStyle.Bold,GraphicsUnit.Point)};
            bar.Controls.Add(name);Controls.Add(stage);Controls.Add(bar);
            debounce=new System.Windows.Forms.Timer{Interval=140};debounce.Tick+=delegate{debounce.Stop();Reload();};
            Shown+=delegate{Reload();stage.Focus();};
            FormClosed+=delegate{debounce.Stop();debounce.Dispose();if(watcher!=null)watcher.Dispose();};
            KeyDown+=delegate(object sender,KeyEventArgs e){if(e.KeyCode==Keys.F5){Reload();e.Handled=true;}};
        }
        private Button Button(string label,int width,Action action){
            Button b=new Button{Text=label,Width=width,Height=31,Margin=new Padding(3,0,0,0),BackColor=Palette.Surface,ForeColor=Palette.Ink,FlatStyle=FlatStyle.Flat,Font=new Font("Segoe UI",9,FontStyle.Regular,GraphicsUnit.Point)};
            b.FlatAppearance.BorderSize=0;b.FlatAppearance.MouseOverBackColor=Palette.Border;b.Click+=delegate{action();};return b;
        }
        public void Reload() {
            try{
                if(store==null)store=new Store(Store.DefaultDirectory);
                current=store.Read(150);stage.SetState(current,null);
                if(watcher==null)try{
                    watcher=new FileSystemWatcher(store.DirectoryPath,"state.json");
                    watcher.NotifyFilter=NotifyFilters.LastWrite|NotifyFilters.FileName|NotifyFilters.Size|NotifyFilters.CreationTime;
                    watcher.SynchronizingObject=this;
                    watcher.Changed+=Changed;watcher.Created+=Changed;watcher.Deleted+=Changed;watcher.Renamed+=delegate(object s,RenamedEventArgs e){ScheduleReload();};
                    watcher.Error+=delegate{if(watcher!=null){watcher.Dispose();watcher=null;}stage.SetState(current,"Автообновление недоступно; нажмите F5.");};
                    watcher.EnableRaisingEvents=true;
                }catch(Exception e){if(watcher!=null){watcher.Dispose();watcher=null;}stage.SetState(current,e.Message+" · F5");}
            }catch(Exception e){stage.SetState(current,e.Message);}
        }
        private void Changed(object sender,FileSystemEventArgs e){ScheduleReload();}
        private void ScheduleReload(){debounce.Stop();debounce.Start();}
        public void ToggleMini(){
            if(!mini){previous=Size;mini=true;MinimumSize=new Size(220,230);bar.Visible=false;stage.SetMini(true);Size=new Size(246,258);TopMost=true;}
            else{mini=false;TopMost=false;bar.Visible=true;stage.SetMini(false);MinimumSize=new Size(660,445);Size=previous;}
            stage.Focus();
        }
        private static string TaskDetail(TaskRecord t){
            StringBuilder sb=new StringBuilder();
            sb.AppendLine(t.title);sb.AppendLine(Commands.Label(t.status)+(t.progress.HasValue?" · "+t.progress.Value+"%":" · процент неизвестен"));
            if(!String.IsNullOrEmpty(t.detail))sb.AppendLine(t.detail);
            if(!String.IsNullOrEmpty(t.tool))sb.AppendLine("Инструмент, указанный исполнителем: "+t.tool);
            if(t.etaSeconds.HasValue && t.status=="running")sb.AppendLine("Примерное время: "+Math.Max(1,(int)Math.Ceiling(t.etaSeconds.Value/60.0))+" мин");
            if(!String.IsNullOrEmpty(t.project))sb.AppendLine("Проект: "+t.project);
            if(!String.IsNullOrEmpty(t.resume)){sb.AppendLine("Продолжение:");sb.AppendLine(t.resume);}
            DateTime d;if(DateTime.TryParse(t.updated,null,System.Globalization.DateTimeStyles.RoundtripKind,out d))sb.AppendLine("Обновлено: "+d.ToLocalTime().ToString("dd.MM.yyyy HH:mm"));
            return sb.ToString();
        }
        public void ShowTask(string id){TaskRecord t;if(current.tasks.TryGetValue(id,out t))ShowText("Задача",TaskDetail(t),t.resume);}
        public void ShowHistory(){ShowList("История",Commands.Sorted(current).Where(Commands.Done),"История пока пуста.");}
        public void ShowDeferred(){ShowList("Отложенные задачи",Commands.Sorted(current).Where(t=>t.status=="deferred"),"Нет отложенных задач.");}
        private void ShowList(string title,IEnumerable<TaskRecord> list,string empty){
            List<TaskRecord> rows=list.ToList();StringBuilder s=new StringBuilder();
            foreach(TaskRecord t in rows){s.Append(TaskDetail(t));s.AppendLine("──────────────────────────────────");s.AppendLine();}
            ShowText(title,rows.Count==0?empty:s.ToString(),null);
        }
        public void ShowProjects(){
            StringBuilder s=new StringBuilder();
            foreach(ProjectRecord p in current.projects.Values.OrderByDescending(x=>x.updated,StringComparer.Ordinal)){
                s.AppendLine(p.title);if(!String.IsNullOrEmpty(p.detail))s.AppendLine(p.detail);
                foreach(TaskRecord t in Commands.Sorted(current).Where(x=>x.project==p.id))s.AppendLine("• "+Commands.Label(t.status)+" · "+t.title+(t.progress.HasValue?" · "+t.progress.Value+"%":""));
                s.AppendLine("──────────────────────────────────");s.AppendLine();
            }
            ShowText("Проекты",s.Length==0?"Пока нет проектов.":s.ToString(),null);
        }
        private void ShowText(string heading,string value,string resume){
            using(Form dialog=new Form{Text=heading,StartPosition=FormStartPosition.CenterParent,Size=new Size(560,435),MinimumSize=new Size(440,320),BackColor=Palette.Bg,ForeColor=Palette.Ink,MinimizeBox=false,MaximizeBox=false,ShowInTaskbar=false}){
                RichTextBox box=new RichTextBox{Dock=DockStyle.Fill,ReadOnly=true,Text=value,BackColor=Palette.Bg,ForeColor=Palette.Ink,BorderStyle=BorderStyle.None,Font=new Font("Segoe UI",10,FontStyle.Regular,GraphicsUnit.Point),DetectUrls=false,HideSelection=false};
                Panel pad=new Panel{Dock=DockStyle.Fill,Padding=new Padding(16),BackColor=Palette.Bg};pad.Controls.Add(box);
                FlowLayoutPanel buttons=new FlowLayoutPanel{Dock=DockStyle.Bottom,Height=47,FlowDirection=FlowDirection.RightToLeft,Padding=new Padding(10,7,8,7),BackColor=Palette.Surface};
                buttons.Controls.Add(Button("Закрыть",90,delegate(){dialog.Close();}));
                if(!String.IsNullOrEmpty(resume))buttons.Controls.Add(Button("Копировать продолжение",200,delegate(){try{Clipboard.SetText(resume);}catch(Exception e){MessageBox.Show(dialog,e.Message,"Буфер обмена");}}));
                dialog.Controls.Add(pad);dialog.Controls.Add(buttons);dialog.ShowDialog(this);
            }
        }
    }
    public static class GuiProgram {
        [DllImport("user32.dll")]private static extern bool SetProcessDPIAware();
        [STAThread] public static void Main(){
            try{SetProcessDPIAware();}catch{}
            Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
            bool created;
            using(Mutex instance=new Mutex(true,@"Local\Dotster.Gui",out created)){
                if(!created){MessageBox.Show("Панель уже открыта.","Dotster",MessageBoxButtons.OK,MessageBoxIcon.Information);return;}
                try{Application.Run(new StudioWindow());}
                finally{instance.ReleaseMutex();}
            }
        }
    }
}
