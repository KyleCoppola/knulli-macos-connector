using System;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

[assembly: AssemblyTitle("Unofficial Knulli Connector for Windows")]
[assembly: AssemblyProduct("Unofficial Knulli Connector")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]
[assembly: AssemblyInformationalVersion("1.0.0-preview.1")]

namespace KnulliPreview {
    sealed class Window : Form {
        static readonly Color Surface=Color.FromArgb(40,40,45), Ink=Color.FromArgb(247,247,248),
            Muted=Color.FromArgb(191,192,201), Accent=Color.FromArgb(255,150,62), Dark=Color.FromArgb(26,26,29);
        readonly Button pick,connect,browse,backup,cancel;
        readonly Label tool,status,detail,summary;
        readonly ComboBox roots;
        readonly TreeView files;
        readonly CheckBox agree;
        readonly ProgressBar bar;
        string adb;
        Usb device;
        CancellationTokenSource running;

        static Label Line(string text,float size,Color color,bool bold=false) {
            return new Label{Text=text,Font=new Font("Segoe UI",size,bold?FontStyle.Bold:FontStyle.Regular),
                ForeColor=color,Dock=DockStyle.Fill,TextAlign=ContentAlignment.MiddleLeft,UseMnemonic=false,Margin=Padding.Empty};
        }
        // The standard disabled text uses a system color intended for light buttons.
        sealed class PreviewButton : Button {
            protected override void OnPaint(PaintEventArgs e) {
                if(Enabled){base.OnPaint(e);return;}
                e.Graphics.Clear(BackColor);
                TextRenderer.DrawText(e.Graphics,Text,Font,ClientRectangle,Color.FromArgb(181,181,191),
                    TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis);
            }
        }
        static Button ButtonFor(string name,string caption,EventHandler action,bool main=false) {
            var b=new PreviewButton{Name=name,Text=caption,Dock=DockStyle.Fill,FlatStyle=FlatStyle.Flat,
                Margin=new Padding(0,4,0,4),Cursor=Cursors.Hand,Font=new Font("Segoe UI",10,FontStyle.Bold)};
            b.FlatAppearance.BorderSize=0;
            b.EnabledChanged+=(s,e)=>PaintButton(b,main);
            PaintButton(b,main);
            b.Click+=action;
            return b;
        }
        static void PaintButton(Button b,bool main) {
            b.BackColor=!b.Enabled?Color.FromArgb(62,62,68):main?Accent:Color.FromArgb(73,73,81);
            b.ForeColor=main&&b.Enabled?Dark:Ink;
        }
        static TableLayoutPanel Stack(params int[] rows) {
            var p=new TableLayoutPanel{ColumnCount=1,RowCount=rows.Length,Dock=DockStyle.Fill,Margin=Padding.Empty};
            p.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
            foreach(int h in rows)p.RowStyles.Add(h==0?new RowStyle(SizeType.Percent,100):new RowStyle(SizeType.Absolute,h));
            return p;
        }
        static TableLayoutPanel Across(params int[] columns) {
            var p=new TableLayoutPanel{ColumnCount=columns.Length,RowCount=1,Dock=DockStyle.Fill,Margin=Padding.Empty};
            p.RowStyles.Add(new RowStyle(SizeType.Percent,100));
            foreach(int w in columns)p.ColumnStyles.Add(w==0?new ColumnStyle(SizeType.Percent,100):new ColumnStyle(SizeType.Absolute,w));
            return p;
        }
        public Window(){
            SuspendLayout();
            Text="Unofficial Knulli Connector   •   Windows USB preview";
            Icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            Font=new Font("Segoe UI",10);BackColor=Dark;ForeColor=Ink;
            AutoScaleDimensions=new SizeF(96,96);AutoScaleMode=AutoScaleMode.Dpi;
            StartPosition=FormStartPosition.CenterScreen;AutoScroll=true;
            ClientSize=new Size(904,622);MinimumSize=new Size(690,480);
            var page=Stack(66,16,0,16,10,62,50);
            page.Padding=new Padding(24,16,24,20);page.MinimumSize=new Size(840,600);
            Controls.Add(page);
            var title=Across(64,0,80,10,86);
            using(var stream=Assembly.GetExecutingAssembly().GetManifestResourceStream("ConnectorIcon"))
            using(var logo=new Icon(stream,64,64))
                title.Controls.Add(new PictureBox{Image=logo.ToBitmap(),Dock=DockStyle.Fill,SizeMode=PictureBoxSizeMode.Zoom,Margin=new Padding(0,2,4,2)},0,0);
            var heading=Stack(38,28);
            heading.Controls.Add(Line("Unofficial Knulli Connector",18,Ink,true),0,0);
            heading.Controls.Add(Line("Windows 1.0.0 Preview 1    /    Read-only USB backup",10,Muted),0,1);
            title.Controls.Add(heading,1,0);
            title.Controls.Add(ButtonFor("help","Help",(s,e)=>ShowDocument("Help",HelpText)),2,0);
            title.Controls.Add(ButtonFor("license","License",(s,e)=>{
                using(var r=new StreamReader(Assembly.GetExecutingAssembly().GetManifestResourceStream("ConnectorLicense.txt")))
                    ShowDocument("License",r.ReadToEnd());
            }),4,0);
            foreach(Control c in title.Controls)if(c is Button)c.Margin=new Padding(0,13,0,13);
            page.Controls.Add(title,0,0);
            var panes=Across(320,16,0);
            var setup=Stack(36,54,48,34,70,48,0);
            setup.Padding=new Padding(18,12,18,14);setup.BackColor=Surface;
            setup.Controls.Add(Line("1   Connect over USB",13,Accent,true),0,0);
            setup.Controls.Add(Line("Close games. Connect one awake handheld with ADB enabled.",10,Muted),0,1);
            pick=ButtonFor("pick","Choose adb.exe…",Choose);
            setup.Controls.Add(pick,0,2);
            tool=Line("Use Google’s Windows Platform-Tools.",9.5f,Muted);
            setup.Controls.Add(tool,0,3);
            agree=new CheckBox{Name="agree",Text="I accept the non-commercial license and understand the preview limits.",
                Dock=DockStyle.Fill,Margin=Padding.Empty,UseVisualStyleBackColor=false};
            agree.CheckedChanged+=(s,e)=>{if(!agree.Checked)ResetDevice();RefreshButtons();};
            setup.Controls.Add(agree,0,4);
            connect=ButtonFor("connect","Connect via USB",Connect);
            setup.Controls.Add(connect,0,5);
            setup.Controls.Add(Line("This app never writes to your handheld.",9.5f,Muted),0,6);
            panes.Controls.Add(setup,0,0);
            var preview=Stack(36,50,46,0,34);
            preview.Padding=new Padding(18,12,18,12);preview.BackColor=Surface;
            preview.Controls.Add(Line("2   Review saves",13,Accent,true),0,0);
            preview.Controls.Add(Line("Choose the folder your games use. The ZIP includes every visible file in that folder.",10,Muted),0,1);
            var location=Across(0,10,100);
            roots=new ComboBox{Name="roots",AccessibleName="Save folder",DropDownStyle=ComboBoxStyle.DropDownList,
                Dock=DockStyle.Fill,Margin=new Padding(0,8,0,0),FlatStyle=FlatStyle.Flat,DropDownWidth=470};
            roots.SelectedIndexChanged+=(s,e)=>{
                ClearPreview();
                if(roots.SelectedIndex>=0)status.Text="Select Preview to review this folder.";
                RefreshButtons();
            };
            browse=ButtonFor("browse","Preview",Browse);
            location.Controls.Add(roots,0,0);location.Controls.Add(browse,2,0);
            preview.Controls.Add(location,0,2);
            files=new TreeView{Name="files",AccessibleName="Save files",Dock=DockStyle.Fill,Margin=new Padding(0,6,0,0),
                BorderStyle=BorderStyle.None,BackColor=Dark,ForeColor=Ink,LineColor=Muted,ItemHeight=26,ShowLines=false,
                FullRowSelect=true,HideSelection=false,ShowNodeToolTips=true};
            preview.Controls.Add(files,0,3);
            summary=Line("Connect to see available save folders.",9.5f,Muted);
            preview.Controls.Add(summary,0,4);
            panes.Controls.Add(preview,2,0);page.Controls.Add(panes,0,2);
            bar=new ProgressBar{Dock=DockStyle.Fill,AccessibleName="Backup progress",Margin=Padding.Empty};
            page.Controls.Add(bar,0,4);
            status=Line("Ready. No device has been accessed.",10.5f,Ink,true);status.Name="status";
            page.Controls.Add(status,0,5);
            var actions=Across(0,100,12,216);
            detail=Line("Keep an independent copy of your saves.",9.5f,Muted);
            actions.Controls.Add(detail,0,0);
            cancel=ButtonFor("cancel","Cancel",(s,e)=>CancelJob());
            actions.Controls.Add(cancel,1,0);
            backup=ButtonFor("backup","Choose folder && back up…",Start,true);
            actions.Controls.Add(backup,3,0);
            page.Controls.Add(actions,0,6);
            RefreshButtons();
            FormClosing+=(s,e)=>{if(running!=null){e.Cancel=true;CancelJob();}};
            ResumeLayout(true);
        }
        void CancelJob() {
            if(running==null)return;
            cancel.Enabled=false;
            status.Text="Stopping. Wait for cancellation to finish before closing.";
            running.Cancel();
        }
        void RefreshButtons(){
            bool idle=running==null;
            pick.Enabled=agree.Enabled=idle;
            connect.Enabled=idle && adb!=null && agree.Checked;
            roots.Enabled=idle && device!=null;
            browse.Enabled=roots.Enabled && roots.SelectedIndex>=0;
            backup.Enabled=browse.Enabled && files.Nodes.Count>0;
            cancel.Enabled=!idle;
        }
        void ClearPreview(){
            files.Nodes.Clear();
            summary.Text=device==null?"Connect to see available save folders.":"Choose a save folder and select Preview.";
            bar.Value=0;
        }
        void ResetDevice(){
            device=null;
            roots.Items.Clear();
            ClearPreview();
            connect.Text="Connect via USB";
            status.Text="Ready to connect.";
        }
        void Choose(object sender,EventArgs args){
            using(var d=new OpenFileDialog{Title="Choose Google’s adb.exe from Windows Platform-Tools",Filter="Android Debug Bridge|adb.exe",CheckFileExists=true,RestoreDirectory=true}){
                if(d.ShowDialog(this)!=DialogResult.OK)return;
                SelectTool(d.FileName);
            }
        }
        internal void SelectTool(string path) {
            ResetDevice();
            adb=null;
            try {
                if(!string.Equals(Path.GetFileName(path),"adb.exe",StringComparison.OrdinalIgnoreCase)||
                   !Backup.LocalDirectory(Path.GetDirectoryName(path))||!File.Exists(path)||
                   (File.GetAttributes(path)&FileAttributes.ReparsePoint)!=0)throw new IOException();
                adb=path;
                tool.Text="adb.exe selected for this session.";
            }catch(Exception) {
                tool.Text="Choose a local, trusted copy of adb.exe.";
                status.Text="This path is unavailable or uses a link.";
            }
            RefreshButtons();
        }
        internal void UseConnection(string path,Usb connected) {
            SelectTool(path);
            if(adb==null)return;
            agree.Checked=true;
            DisplayDevice(connected);
            RefreshButtons();
        }
        async Task Job(string message,Func<CancellationToken,Task> work) {
            if(running!=null)return;
            running=new CancellationTokenSource();
            bar.Value=0;status.Text=message;detail.Text="Keep the handheld awake and connected.";RefreshButtons();
            try { await work(running.Token); }
            catch(OperationCanceledException){Failed("Cancelled. No backup was finalized.");}
            catch(Stop e){Failed(e.Message);}
            catch(Exception){Failed("Could not complete the operation. Check local storage, USB mode and Platform-Tools.");}
            finally{running.Dispose();running=null;RefreshButtons();}
        }
        void Failed(string message){
            bar.Value=0;status.Text=message;
            detail.Text="Any .partial file is incomplete. Never use it as a backup.";
        }
        async void Connect(object sender,EventArgs args){
            if(!connect.Enabled)return;
            if(MessageBox.Show(this,"Run the selected adb.exe and check one USB handheld for save folders?\n\nADB may start a local server. Do not approve a new trust prompt on a live device.",
                "Check USB storage",MessageBoxButtons.OKCancel,MessageBoxIcon.Question,MessageBoxDefaultButton.Button2)!=DialogResult.OK)return;
            ResetDevice();
            await Job("Checking USB storage…",async token=>{
                var found=await Task.Run(()=>new Usb(adb,token),token);
                token.ThrowIfCancellationRequested();
                DisplayDevice(found);
            });
        }
        internal void DisplayDevice(Usb found) {
            device=found;
            foreach(var root in device.Roots)roots.Items.Add(root+"/saves");
            if(roots.Items.Count==1)roots.SelectedIndex=0;
            summary.Text="Choose the active folder and select Preview.";
            connect.Text="Scan again";
            status.Text=roots.Items.Count==1?"Connected. One save folder found.":"Connected. Multiple save folders found. Check which one your games use.";
            detail.Text="USB connected. No files copied.";
        }
        async void Browse(object sender,EventArgs args){
            if(!browse.Enabled)return;
            ClearPreview();
            await Job("Listing visible save files…",async token=>{
                string path=(string)roots.SelectedItem;
                device.ChooseRoot(path.Substring(0,path.Length-"/saves".Length));
                var names=await Task.Run(()=>device.Preview(token),token);
                token.ThrowIfCancellationRequested();
                DisplayFiles(names);
            });
        }
        internal void DisplayFiles(string[] names){
            files.BeginUpdate();
            try{
                files.Nodes.Clear();
                foreach(var name in names){
                    var parts=name.Split('/');
                    var nodes=files.Nodes;
                    for(int i=1;i<parts.Length;i++) {
                        string part=parts[i];
                        var node=nodes[part];
                        if(node==null) {
                            node=nodes.Add(part,part);
                            if(i+1<parts.Length)node.ForeColor=Accent;
                        }
                        nodes=node.Nodes;
                    }
                }
            }finally{files.EndUpdate();}
            summary.Text=names.Length.ToString("N0")+" visible files   •   Hidden items excluded";
            status.Text=names.Length==0?"No visible saves here. Check the card or choose another folder.":"Preview ready. Choose a private local folder for the new ZIP.";
            detail.Text="The backup includes the whole preview, regardless of selection.";
            RefreshButtons();
        }
        async void Start(object sender,EventArgs args){
            if(!backup.Enabled||!agree.Checked||device==null)return;
            string folder;
            using(var d=new FolderBrowserDialog{Description="Choose a short private local folder outside cloud sync."}){
                if(d.ShowDialog(this)!=DialogResult.OK)return;
                folder=d.SelectedPath;
            }
            try{if(folder.Length>160||!Backup.LocalDirectory(folder))throw new IOException();}
            catch(Exception){status.Text="Choose a short local folder on a fixed drive without links.";return;}
            if(MessageBox.Show(this,"Create a verified ZIP of all current visible saves?\n\nFrom   "+device.Root+"/saves\nTo   "+folder+
                "\n\nKeep games closed. This may take several minutes. Nothing will be written to the handheld.",
                "Start USB backup",MessageBoxButtons.OKCancel,MessageBoxIcon.Question,MessageBoxDefaultButton.Button2)!=DialogResult.OK)return;
            await Job("Starting backup…",async token=>{
                var job=running;
                Action<string,int> report=(text,value)=>BeginInvoke(new Action(()=>{if(running==job&&!token.IsCancellationRequested){status.Text=text;bar.Value=value;}}));
                var output=await Task.Run(()=>Backup.Run(device,folder,token,report),token);
                bar.Value=100;status.Text="ZIP verified. Keep another independent copy.";detail.Text=Path.GetFileName(output);
            });
        }
        void ShowDocument(string title,string content){
            using(var dialog=new Form{Text=title+"   /   Unofficial Knulli Connector",StartPosition=FormStartPosition.CenterParent,Size=new Size(670,510),MinimumSize=new Size(440,330),Font=Font}){
                var body=new TextBox{ReadOnly=true,Multiline=true,Text=content.Replace("\r\n","\n").Replace("\n","\r\n"),Dock=DockStyle.Fill,ScrollBars=ScrollBars.Vertical,BackColor=Color.White,ForeColor=Dark};
                var close=new Button{Text="Close",Dock=DockStyle.Bottom,Height=42,DialogResult=DialogResult.OK};
                dialog.Controls.Add(body);dialog.Controls.Add(close);dialog.AcceptButton=close;dialog.CancelButton=close;
                dialog.Shown+=(s,e)=>body.Select(0,0);dialog.ShowDialog(this);
            }
        }
        const string HelpText=@"Unofficial Knulli Connector   /   Windows 1.0.0 Preview 1
Modified December 31, 2026. This Windows edition is separate from the original Mac app. No affiliation with KNULLI, Batocera or Anbernic. No warranty.

1. Get Android SDK Platform-Tools for Windows from Google at https://developer.android.com/tools/releases/platform-tools and extract the complete folder locally. Select its adb.exe. Only choose a trusted copy. Review License before accepting.

2. Close games and sync tools. Connect one awake handheld in ADB mode with a data cable. Connect via USB checks for save folders. ADB may start a local server and create local keys. Do not authorize a new computer on a live device for testing.

3. Preview the folder your games use. Standard locations are /userdata/saves and saves directly under cards in /media or /mnt. Aliases of the same directory appear once. The app cannot identify every custom layout. Verify the contents yourself. Previewing a file does not limit the backup to that file.

4. Select a short private folder outside cloud sync. The ZIP contains all visible regular files in the selected save folder at backup time. Links and conflicting Windows names stop the backup. Hidden files, timestamps, permissions and empty directories are excluded. Limits are 512 MiB per file and 16 MiB per inventory.

5. Keep the device awake until verification finishes. The app checks each ZIP entry against SHA-256 values and reads the source checksums again. Failed or cancelled runs can leave a private .partial file. Never restore from it. Extract a completed ZIP into a separate empty folder and keep a second copy.

USB reads only. No uploads, pairing, restore, firmware updates or deletion. Windows and ADB may retain history. Never publish saves, serial numbers, screenshots of personal data or local paths.";
        [STAThread] static void Main(){
            Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new Window());
        }
    }
}
