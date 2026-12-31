using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Form=System.Windows.Forms;
using Frame=System.Windows.Window;

namespace KnulliPreview {
    sealed partial class Desktop {
        internal readonly Frame View;
        readonly bool testing;
        readonly string home;
        readonly DispatcherTimer timer=new DispatcherTimer();
        Form.NotifyIcon tray;
        PcFiles pc;
        Handheld device;
        string here="",there="",cutPath,cutSide;
        Item cutItem;
        Files cutStore;
        CancellationTokenSource running;
        bool quit,approved,loading;
        static readonly Brush orange=BrushOf("#FA8D2E"),ink=BrushOf("#F6F6F8"),raised=BrushOf("#39393E"),dark=BrushOf("#1A1A1D");
        static readonly string[] Folders={"","system","roms","bios","saves","screenshots","themes","music","cheats","decorations"};
        static readonly string[] Titles={"User data","System","ROMs","BIOS","Saves","Screenshots","Themes","Music","Cheats","Bezels"};
        static readonly string[] Icons={"\uEDA2","\uE713","\uE7FC","\uE950","\uE74E","\uE722","\uE790","\uE8D6","\uE897","\uE7F4"};
        static Brush BrushOf(string color){return (Brush)new BrushConverter().ConvertFromString(color);}
        internal T UI<T>(string name) where T:FrameworkElement{return (T)View.FindName(name);}
        Button B(string n){return UI<Button>(n);}
        TextBlock Label(string n){return UI<TextBlock>(n);}
        ListBox List(bool local){return UI<ListBox>(local?"PcList":"DeviceList");}
        void Click(string n,Action action){B(n).Click+=(s,e)=>action();}
        static string Resource(string name){
            using(var s=new StreamReader(Assembly.GetExecutingAssembly().GetManifestResourceStream(name)))return s.ReadToEnd();
        }
        public Desktop(bool test=false){
            testing=test;
            home=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"KnulliConnector");
            using(var s=Assembly.GetExecutingAssembly().GetManifestResourceStream("Desktop.xaml"))View=(Frame)XamlReader.Load(s);
            using(var s=Assembly.GetExecutingAssembly().GetManifestResourceStream("ConnectorIcon"))
                View.Icon=BitmapFrame.Create(s,BitmapCreateOptions.None,BitmapCacheOption.OnLoad);
            View.Width=Math.Min(View.Width,SystemParameters.WorkArea.Width);
            View.Height=Math.Min(View.Height,SystemParameters.WorkArea.Height);
            Click("TransferTab",()=>Tab(true));Click("SyncTab",()=>Tab(false));
            Click("Cancel",()=>{if(running!=null){Status("Cancelling…");running.Cancel();}});
            Click("Help",()=>Help(false));Click("Adb",ChooseTool);
            Click("Retry",()=>Connect(false));Click("Remote",()=>Connect(true));
            Click("Shell",()=>{if(device!=null&&Confirm("Open an administrator shell?","Commands run outside the connector's protections and may permanently change this handheld.","Open shell"))
                try{device.Link.Terminal();}catch{Status("Unable to open the shell. Check the connection.");}});
            Click("SaveZip",()=>{
                if(device==null||device.Link.Cable==null)return;
                timer.Stop();
                try{
                    using(var wizard=new Window()){
                        wizard.UseConnection(settings.Adb,device.Link.Cable);
                        wizard.ShowDialog(new Owner(View));
                    }
                }finally{timer.Start();}
            });
            Click("Upload",()=>Copy(true));Click("Download",()=>Copy(false));
            WirePane(true);WirePane(false);
            View.PreviewKeyDown+=(s,e)=>{
                if(e.Key==Key.F1){Help(false);e.Handled=true;}
                if(e.Key==Key.Escape&&running!=null)running.Cancel();
            };
            Tab(true);
            if(!testing)LoadSettings();
            SetupSync();
            Shortcuts();
            Render(true,new List<Item>());Render(false,new List<Item>());
            UpdateEnabled();
            if(test)return;
            tray=new Form.NotifyIcon{Text="Unofficial Knulli Connector",Icon=System.Drawing.Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location),Visible=true};
            var menu=new Form.ContextMenuStrip();
            menu.Items.Add("Open connector",null,(s,e)=>Show());
            menu.Items.Add("Backup / Sync",null,(s,e)=>{Show();Tab(false);});
            menu.Items.Add("Help",null,(s,e)=>{Show();Help(false);});
            menu.Items.Add("Quit",null,(s,e)=>{quit=true;View.Close();});
            tray.ContextMenuStrip=menu;
            tray.DoubleClick+=(s,e)=>Show();
            View.Closing+=(s,e)=>{
                if(running!=null){e.Cancel=true;quit=false;running.Cancel();Status("Stopping. Close after cancellation finishes.");}
                else if(!quit&&settings.Trigger!=0&&device!=null){
                    e.Cancel=true;View.Hide();tray.ShowBalloonTip(2200,"Knulli Connector","Sync monitoring is still active. Choose Quit from the tray to exit.",Form.ToolTipIcon.Info);
                }
            };
            View.Closed+=(s,e)=>{timer.Stop();tray.Dispose();};
            View.Loaded+=(s,e)=>{
                if(settings.Accepted!=Connection.Id(Resource("ConnectorLicense.txt"))){
                    if(!Help(true)){quit=true;View.Close();return;}
                    settings.Accepted=Connection.Id(Resource("ConnectorLicense.txt"));SaveSettings();
                }
                approved=true;
                if(!string.IsNullOrEmpty(settings.Adb))Status("Choose Retry to connect over USB, or Remote for a paired handheld.");
                Local(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments));
                timer.Interval=TimeSpan.FromSeconds(20);timer.Tick+=(o,a)=>Poll();timer.Start();
            };
        }
        sealed class Owner : Form.IWin32Window {
            public IntPtr Handle {get;private set;}
            public Owner(Frame view){Handle=new System.Windows.Interop.WindowInteropHelper(view).Handle;}
        }
        void Show(){View.Show();View.WindowState=WindowState.Normal;View.Activate();}
        void Tab(bool transfer){
            UI<Grid>("BrowserPage").Visibility=transfer?Visibility.Visible:Visibility.Collapsed;
            UI<ScrollViewer>("SyncPage").Visibility=transfer?Visibility.Collapsed:Visibility.Visible;
            foreach(string key in new[]{"TransferTab","SyncTab"}){
                bool chosen=transfer==(key=="TransferTab");
                B(key).Background=chosen?orange:raised;B(key).Foreground=chosen?dark:ink;
            }
        }
        void Status(string message){Label("Status").Text=message;Label("Status").ToolTip=message;}
        void UpdateEnabled(){
            bool idle=running==null,online=device!=null,usb=online&&device.Link.Cable!=null;
            foreach(var name in new[]{"Adb","Retry","Remote","BrowserPage","SyncPage"})UI<FrameworkElement>(name).IsEnabled=idle;
            B("Cancel").IsEnabled=!idle;B("Shell").IsEnabled=idle&&online;B("SaveZip").IsEnabled=idle&&usb;
            B("Upload").IsEnabled=online&&pc!=null&&List(true).SelectedItems.Count>0;
            B("Download").IsEnabled=online&&pc!=null&&List(false).SelectedItems.Count>0;
            foreach(bool local in new[]{true,false}){
                var p=local?"Pc":"Device";
                bool ready=local?pc!=null:online;
                B(p+"Reload").IsEnabled=ready;
                B(p+"Up").IsEnabled=ready&&(local?here:there)!="";
                B(p+"New").IsEnabled=ready;
                B(p+"Rename").IsEnabled=ready&&List(local).SelectedItems.Count==1;
                B(p+"Delete").IsEnabled=ready&&List(local).SelectedItems.Count>0;
                if(!local)B(p+"Folder").IsEnabled=online;
            }
            B("RunSync").IsEnabled=online&&Directory.Exists(settings.Backup);
            B("RestorePoint").IsEnabled=usb&&Directory.Exists(settings.Backup);
            B("Pair").IsEnabled=usb;B("Update").IsEnabled=usb;
        }
        async void Job(string label,Func<CancellationToken,Task> work){
            if(running!=null||!approved)return;
            running=new CancellationTokenSource();
            var token=running.Token;UpdateEnabled();Status(label);
            var progress=UI<ProgressBar>("Progress");progress.Value=0;progress.IsIndeterminate=true;
            try {await work(token);progress.Value=100;}
            catch(OperationCanceledException){Status("Cancelled. Completed items remain. Check any .knulli-partial files before retrying.");}
            catch(Stop e){Status(e.Message);}
            catch(UnauthorizedAccessException){Status("Access denied. Choose another folder or check permissions.");}
            catch(IOException){Status("File operation stopped. Check for a name conflict, a locked file or insufficient space.");}
            catch(Exception){Status("Operation stopped. Check the connection, paths and free space. Originals and completed copies should be reviewed.");}
            finally{progress.IsIndeterminate=false;running.Dispose();running=null;UpdateEnabled();}
        }
        void Progress(string text,int n){
            var job=running;
            View.Dispatcher.BeginInvoke(new Action(()=>{
                if(job!=running||job==null||job.IsCancellationRequested)return;
                var p=UI<ProgressBar>("Progress");p.IsIndeterminate=false;p.Value=n;Status(text);
            }));
        }
        string PickFolder(){
            using(var d=new Form.FolderBrowserDialog{Description="Choose a local folder. Keep private data outside cloud sync."})
                return d.ShowDialog(new Owner(View))==Form.DialogResult.OK?d.SelectedPath:null;
        }
        void ChooseTool(){
            var d=new Microsoft.Win32.OpenFileDialog{Title="Choose Google's Windows Platform-Tools",Filter="Android Debug Bridge|adb.exe",CheckFileExists=true};
            string app=AppDomain.CurrentDomain.BaseDirectory;
            string sdk=Environment.GetEnvironmentVariable("ANDROID_HOME")??Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Android","Sdk");
            foreach(var file in new[]{settings.Adb,Path.Combine(app,"platform-tools","adb.exe"),Path.Combine(sdk,"platform-tools","adb.exe")}){
                if(!File.Exists(file))continue;
                d.InitialDirectory=Path.GetDirectoryName(Path.GetFullPath(file));d.FileName="adb.exe";break;
            }
            if(d.ShowDialog(View)!=true)return;
            if(!Confirm("Use this copy of ADB?",d.FileName+"\n\nUse only the complete official Windows Platform-Tools folder. Connecting runs this program and checks one USB device. No pairing or device writes are requested.","Connect"))return;
            try{
                if(!Backup.LocalDirectory(Path.GetDirectoryName(d.FileName))||!string.Equals(Path.GetFileName(d.FileName),"adb.exe",StringComparison.OrdinalIgnoreCase))
                    throw new IOException();
                settings.Adb=d.FileName;
                settings.AdbHash=PcFiles.FileHash(d.FileName,CancellationToken.None);
                SaveSettings();Connect(false);
            }catch{Status("Choose a trusted copy of adb.exe on a fixed local drive.");}
        }
        void Connect(bool wifi){
            if(!wifi&&!File.Exists(settings.Adb)){ChooseTool();return;}
            if(wifi&&string.IsNullOrEmpty(settings.Pair))settings.Pair=Connection.OnlyPair(home);
            if(wifi&&!Directory.Exists(settings.Pair)){Status("Pair over USB first, under Backup / Sync.");Tab(false);return;}
            Job("Checking the connection…",async t=>{
                Disconnect();
                var target=await Task.Run(()=>{
                    if(!wifi&&PcFiles.FileHash(settings.Adb,t)!=settings.AdbHash)throw new Stop("The ADB executable changed. Choose the trusted copy again.");
                    var link=wifi?new Connection(settings.Pair):new Connection(new Usb(settings.Adb,t));
                    return new Handheld(link,"/userdata",t);
                },t);
                await Attach(target,t);
            });
        }
        void Disconnect(){
            device=null;there="";cutStore=null;baseline=null;
            settings.Active=new Profile();
            Label("BackupPath").Text="No folder selected";
            Label("ConnectionState").Text="Disconnected";
            UI<System.Windows.Shapes.Ellipse>("Light").Fill=orange;
            Label("DeviceTitle").Text="Handheld";Label("Mount").Text="No device";Label("Free").Text="";
            Label("Subtitle").Text="Windows   •   USB and Wi-Fi";Label("Card").Text="Select Retry or connect remotely.";
            Label("SyncRoot").Text="No handheld connected.";
            Render(false,new List<Item>());
        }
        async Task Attach(Handheld target,CancellationToken token){
            var rows=await Task.Run(()=>target.List("",false,token),token);
            token.ThrowIfCancellationRequested();
            device=target;there="";baseline=null;cutStore=null;lost=false;
            Header(target.Board,target.Version,target.Storage,target.Link.Kind,target.Root,target.Free);
            LoadProfile();Render(false,rows);
            Status("Connected. Double-click a folder to browse. Review the selected card before copying.");
            if(settings.Trigger==1)_=View.Dispatcher.BeginInvoke(new Action(()=>Sync(false)));
        }
        internal void Header(string board,string version,string storage,string kind,string mount,string free){
            Label("DeviceTitle").Text=board;Label("Subtitle").Text=board+"   •   "+version+"   •   "+kind;
            Label("Card").Text=storage+"   •   Active share "+mount+"   •   Use the folder icon to switch storage.";
            Label("Mount").Text=mount;Label("Free").Text=free;Label("SyncRoot").Text=storage+"   •   "+mount;
            Label("ConnectionState").Text="Connected   •   "+board+"   •   "+kind;
            UI<System.Windows.Shapes.Ellipse>("Light").Fill=BrushOf("#74DB8B");
        }
        void Local(string root){
            if(string.IsNullOrWhiteSpace(root))return;
            Job("Opening local folder…",async t=>{
                var next=new PcFiles(root);var rows=await Task.Run(()=>next.List("",false,t),t);
                pc=next;here="";Render(true,rows);
                Status(device!=null?"Ready.":File.Exists(settings.Adb)?"Select Retry for USB or Remote for paired Wi-Fi.":"Choose adb.exe from Google’s Windows Platform-Tools to connect.");
            });
        }
        void Navigate(bool local,string path){
            Files side=local?(Files)pc:device;
            if(side==null){Status("Connect a handheld first.");return;}
            Job("Reading folder…",async t=>{
                var rows=await Task.Run(()=>side.List(path,false,t),t);
                if(local)here=path;else there=path;
                Render(local,rows);Status("Ready.");
            });
        }
        async Task RefreshBoth(CancellationToken token) {
            if(pc!=null)Render(true,await Task.Run(()=>pc.List(here,false,token),token));
            if(device!=null)Render(false,await Task.Run(()=>device.List(there,false,token),token));
        }
        internal void Render(bool local,List<Item> items){
            var p=local?"Pc":"Device";
            string path=local?(pc==null?"Select a local folder":pc.Full(here)):(device==null?"Waiting for a connection":Item.Join(device.Root,there).TrimEnd('/'));
            Label(p+"Path").Text=path;Label(p+"Path").ToolTip=path;
            Label(p+"Count").Text=items.Count.ToString("N0")+(items.Count==1?" item":" items");
            List(local).ItemsSource=items.OrderByDescending(x=>x.Folder).ThenBy(x=>x.Name,StringComparer.OrdinalIgnoreCase).ToArray();
            Label(p+"Empty").Text=!local&&device==null?"Connect over USB or Wi-Fi":"Empty folder";
            Label(p+"Empty").Visibility=items.Count==0?Visibility.Visible:Visibility.Collapsed;
            if(!local)Highlight(device==null?null:there.Split('/')[0]);
            UpdateEnabled();
        }
        internal void Highlight(string folder){
            var links=UI<StackPanel>("DeviceLinks");
            for(int i=0;i<links.Children.Count;i++){
                var b=(Button)links.Children[i];
                b.Background=Folders[i]==folder?BrushOf("#503722"):Brushes.Transparent;
            }
        }
        Button Shortcut(string icon,string text,Action click){
            var row=new StackPanel{Orientation=Orientation.Horizontal};
            row.Children.Add(new TextBlock{FontFamily=new FontFamily("Segoe MDL2 Assets"),Text=icon,FontSize=16,VerticalAlignment=VerticalAlignment.Center,Width=27});
            row.Children.Add(new TextBlock{Text=text,FontSize=13,FontWeight=FontWeights.Normal});
            var b=new Button{Background=Brushes.Transparent,Content=row,HorizontalContentAlignment=HorizontalAlignment.Left,Padding=new Thickness(7,8,3,8),Margin=new Thickness(0,1,0,1)};
            b.Click+=(s,e)=>click();return b;
        }
        void Shortcuts(){
            var left=UI<StackPanel>("PcLinks");var right=UI<StackPanel>("DeviceLinks");
            string user=Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            left.Children.Add(Shortcut("\uE80F","Home",()=>Local(user)));
            left.Children.Add(Shortcut("\uE896","Downloads",()=>Local(Path.Combine(user,"Downloads"))));
            left.Children.Add(Shortcut("\uE8A5","Documents",()=>Local(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments))));
            left.Children.Add(Shortcut("\uE7F4","Desktop",()=>Local(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory))));
            left.Children.Add(Shortcut("\uEDA2","Backups",()=>{if(Directory.Exists(settings.Backup))Local(settings.Backup);else Tab(false);}));
            left.Children.Add(Shortcut("\uE710","Add folder",()=>{
                var folder=PickFolder();if(folder==null)return;
                if(!settings.Links.Contains(folder)){settings.Links.Add(folder);AddLink(folder);SaveSettings();}
                Local(folder);
            }));
            foreach(var f in settings.Links)AddLink(f);
            for(int i=0;i<Folders.Length;i++){
                string folder=Folders[i];right.Children.Add(Shortcut(Icons[i],Titles[i],()=>Navigate(false,folder)));
            }
        }
        void AddLink(string folder){
            var b=Shortcut("\uE8B7",new DirectoryInfo(folder).Name,()=>Local(folder));
            UI<StackPanel>("PcLinks").Children.Add(b);b.ToolTip=folder;
            var remove=new MenuItem{Header="Remove shortcut"};
            remove.Click+=(s,e)=>{settings.Links.Remove(folder);UI<StackPanel>("PcLinks").Children.Remove(b);SaveSettings();};
            b.ContextMenu=new ContextMenu();b.ContextMenu.Items.Add(remove);
        }
        void Cards(){
            if(device==null)return;
            var menu=new ContextMenu();
            foreach(var folder in device.Cards){
                var entry=new MenuItem{Header=folder,IsChecked=device.Root==folder};
                entry.Click+=(s,e)=>Job("Checking storage…",async t=>{
                    var h=await Task.Run(()=>new Handheld(device.Link,folder,t),t);await Attach(h,t);
                });menu.Items.Add(entry);
            }
            menu.PlacementTarget=B("DeviceFolder");menu.IsOpen=true;
        }
        void WirePane(bool local){
            string side=local?"Pc":"Device";
            var list=List(local);
            Func<string> current=()=>local?here:there;
            Click(side+"Folder",()=>{if(local)Local(PickFolder());else Cards();});
            Click(side+"Up",()=>Navigate(local,Item.Parent(current())));
            Click(side+"Reload",()=>Navigate(local,current()));
            Click(side+"New",()=>Edit(local,"New"));Click(side+"Rename",()=>Edit(local,"Rename"));Click(side+"Delete",()=>Edit(local,"Delete"));
            list.SelectionChanged+=(s,e)=>UpdateEnabled();
            Action open=()=>{
                var f=list.SelectedItem as Item;
                if(f!=null&&f.Folder&&!f.Blocked)Navigate(local,f.Path);
            };
            list.MouseDoubleClick+=(s,e)=>open();
            list.KeyDown+=(s,e)=>{
                if(e.Key==Key.Enter)open();
                if(e.Key==Key.Back)Navigate(local,Item.Parent(current()));
                if(e.Key==Key.Delete)Edit(local,"Delete");
                if(e.Key==Key.F2)Edit(local,"Rename");
                if(Keyboard.Modifiers==ModifierKeys.Control){
                    if(e.Key==Key.X)Edit(local,"Cut");
                    if(e.Key==Key.V)Edit(local,"Paste");
                    if(e.Key==Key.C)Copy(local);
                }
            };
            var menu=new ContextMenu();
            foreach(var action in new[]{"Open",local?"Copy to handheld":"Copy to PC","New","Rename","Cut","Paste","Delete"}){
                var entry=new MenuItem{Header=action};
                entry.Click+=(s,e)=>{if(action=="Open")open();else if(action.StartsWith("Copy"))Copy(local);else Edit(local,action);};
                menu.Items.Add(entry);
            }
            list.ContextMenu=menu;
            Point start=new Point();
            list.PreviewMouseLeftButtonDown+=(s,e)=>start=e.GetPosition(list);
            list.MouseMove+=(s,e)=>{
                if(e.LeftButton==MouseButtonState.Pressed&&list.SelectedItems.Count>0&&(start-e.GetPosition(list)).Length>9)
                    DragDrop.DoDragDrop(list,new DataObject("Connector.Pane",side),DragDropEffects.Copy);
            };
            list.Drop+=(s,e)=>{if((e.Data.GetData("Connector.Pane") as string)==(local?"Device":"Pc"))Copy(!local);};
        }
        void Edit(bool local,string action){
            Files side=local?(Files)pc:device;if(side==null||running!=null)return;
            var selected=List(local).SelectedItems.Cast<Item>().ToArray();
            if((action!="New"&&action!="Paste")&&(selected.Length==0||selected.Any(i=>i.Blocked)))return;
            if((action=="Cut"||action=="Rename")&&selected.Length!=1)return;
            string dir=local?here:there;
            string name="";
            if(action=="Cut"){cutStore=side;cutItem=selected[0];cutPath=cutItem.Path;cutSide=local?"PC":"handheld";Status("Cut on "+cutSide+". Paste into a folder on the same side.");return;}
            if(action=="Paste"){
                if(cutStore!=side){Status("Cut and paste stay on one side. Use an arrow to copy across.");return;}
                name=cutPath.Split('/').Last();
            }else if(action=="Rename"||action=="New"){
                name=Prompt(action=="Rename"?"Rename item":"New folder",action=="Rename"?selected[0].Name:"");
                if(name==null)return;
                if(name.Contains("/")||name.Contains("\\")){Status("Enter a single name without slashes.");return;}
            }
            string target=Item.Join(dir,name);
            string origin=action=="Paste"?cutPath:selected.Length>0?selected[0].Path:"";
            if(action=="Delete"&&!Confirm("Move to trash on "+(local?"this PC":"the handheld")+"?",
                selected.Length+" selected in "+side.Root+"\nItems and their contents will move to hidden .knulli-trash- names in their current folders. Recover by renaming to unused names.\n\n"+
                string.Join("\n",selected.Select(i=>i.Path)),"Move to trash"))return;
            if(!local&&action!="Delete"&&!Confirm("Change the handheld?",side.Root+"\n"+action+"   "+origin+"\nDestination   "+target,"Apply"))return;
            var moving=action=="Paste"?cutItem:selected.FirstOrDefault();
            Job("Updating folder…",async t=>{
                await Task.Run(()=>{
                    if(action=="Delete"){
                        foreach(var f in selected){
                            if(!f.Same(side.Lookup(f.Path,t)))throw new Stop("Selection changed. Refresh the folder first.");
                            side.Trash(f.Path,t);
                        }
                    }else {
                        Item.Validate(target);
                        if(side.Lookup(target,t)!=null)throw new Stop("Name already exists.");
                        if(action=="New")side.Make(target,t);
                        else{
                            if(moving==null||!moving.Same(side.Lookup(origin,t)))throw new Stop("Selection changed. Refresh the folder first.");
                            if(target.StartsWith(origin+"/",StringComparison.OrdinalIgnoreCase))throw new Stop("Cannot move a folder into itself.");
                            side.Move(origin,target,t);
                        }
                    }
                },t);
                cutStore=null;
                Render(local,await Task.Run(()=>side.List(dir,false,t),t));Status("Folder updated.");
            });
        }
        void Copy(bool upload){
            if(pc==null||device==null||running!=null)return;
            var selected=List(upload).SelectedItems.Cast<Item>().ToArray();if(selected.Length==0)return;
            Job("Checking for collisions…",async t=>{
                var changes=await Task.Run(()=>Transfers.Manual(upload?(Files)pc:device,upload?(Files)device:pc,upload?there:here,selected,t),t);
                if(!Review(changes,pc.Root,device.Root)){Status("Cancelled before copying.");return;}
                await Task.Run(()=>Transfers.Run(pc,device,changes,device.Link.IdCode,t,Progress),t);
                await RefreshBoth(t);Status("Copy complete. File checksums verified.");
            });
        }
        [STAThread] static void Main(){
            var app=new Application();
            app.DispatcherUnhandledException+=(s,e)=>{e.Handled=true;MessageBox.Show("Operation stopped. Check the selected folders and connection before retrying.","Knulli Connector");};
            var desktop=new Desktop();
            app.Run(desktop.View);
        }
    }
}
