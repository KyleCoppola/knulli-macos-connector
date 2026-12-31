using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Frame=System.Windows.Window;

namespace KnulliPreview {
    sealed class Profile {
        public string Folder="";
        public string[] Include={"saves"};
        public int Trigger;
        public bool Replace;
    }
    sealed class Settings {
        public string Accepted="",Adb="",AdbHash="",Pair="";
        public bool Wifi;
        public List<string> Links=new List<string>();
        public Dictionary<string,Profile> Profiles=new Dictionary<string,Profile>();
        [ScriptIgnore] public Profile Active=new Profile();
        [ScriptIgnore] public int Trigger {get{return Active.Trigger;}}
        [ScriptIgnore] public string Backup {get{return Active.Folder;}}
    }
    sealed partial class Desktop {
        Settings settings=new Settings();
        string baseline;
        string OptionsFile {get{return Path.Combine(home,"settings.json");}}
        string Scope {get{return device.Link.IdCode+"-"+device.CardId;}}
        void LoadSettings(){
            try{
                if(File.Exists(OptionsFile)&&Backup.LocalDirectory(home)){
                    var saved=new JavaScriptSerializer().Deserialize<Settings>(File.ReadAllText(OptionsFile));
                    if(saved!=null&&saved.Profiles!=null&&saved.Links!=null)settings=saved;
                }
            }catch{Status("Saved preferences could not be opened. Review the settings before connecting.");}
        }
        void SaveSettings(){
            if(testing||loading)return;
            try{
                Directory.CreateDirectory(home);
                if(!Backup.LocalDirectory(home))throw new IOException();
                string temp=OptionsFile+"."+Guid.NewGuid().ToString("N");
                File.WriteAllText(temp,new JavaScriptSerializer().Serialize(settings));
                if(File.Exists(OptionsFile))File.Replace(temp,OptionsFile,null);else File.Move(temp,OptionsFile);
            }catch{Status("Could not save settings. Keep the session open or choose the folders again next time.");}
        }
        void LoadProfile(){
            loading=true;
            Profile profile;
            if(!settings.Profiles.TryGetValue(Scope,out profile)){
                profile=new Profile();settings.Profiles.Add(Scope,profile);
            }
            settings.Active=profile;
            foreach(CheckBox c in UI<System.Windows.Controls.Primitives.UniformGrid>("Choices").Children)
                c.IsChecked=profile.Include.Contains((string)c.Tag);
            UI<CheckBox>("Replace").IsChecked=profile.Replace;
            UI<ComboBox>("Trigger").SelectedIndex=profile.Trigger;
            Label("BackupPath").Text=profile.Folder==""?"No folder selected":profile.Folder;
            Label("BackupPath").ToolTip=profile.Folder;
            loading=false;
        }
        Frame Dialog(string title,FrameworkElement content,string ok,string cancel) {
            var frame=new Frame{Owner=View,Title=title,WindowStartupLocation=WindowStartupLocation.CenterOwner,
                Background=raised,Foreground=ink,FontFamily=View.FontFamily,FontSize=14,Width=675,Height=490,
                MinHeight=290,MinWidth=470,Resources=View.Resources,ShowInTaskbar=false,Icon=View.Icon};
            var wrap=new DockPanel{Margin=new Thickness(20)};
            var caption=new TextBlock{Text=title,FontWeight=FontWeights.SemiBold,FontSize=19,Margin=new Thickness(0,0,0,14)};
            DockPanel.SetDock(caption,Dock.Top);wrap.Children.Add(caption);
            var row=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right,Margin=new Thickness(0,14,0,0)};
            DockPanel.SetDock(row,Dock.Bottom);wrap.Children.Add(row);
            var close=new Button{Content=cancel,IsCancel=true};row.Children.Add(close);
            frame.Loaded+=(s,e)=>close.Focus();
            close.Click+=(s,e)=>frame.DialogResult=false;
            if(ok!=null){
                var accept=new Button{Content=ok,Background=orange,Foreground=dark};
                accept.Click+=(s,e)=>frame.DialogResult=true;row.Children.Add(accept);
            }
            wrap.Children.Add(content);frame.Content=wrap;
            return frame;
        }
        static TextBox Reader(string text){
            return new TextBox{Text=text,IsReadOnly=true,AcceptsReturn=true,TextWrapping=TextWrapping.Wrap,
                Foreground=ink,Background=dark,Padding=new Thickness(14),BorderThickness=new Thickness(0),
                VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
        }
        bool Confirm(string title,string text,string ok){
            var d=Dialog(title,Reader(text),ok,"Cancel");if(text.Length<300)d.Height=295;
            return d.ShowDialog()==true;
        }
        string Prompt(string title,string initial){
            var input=new TextBox{Text=initial,Margin=new Thickness(0,12,0,0),Padding=new Thickness(10),VerticalAlignment=VerticalAlignment.Top};
            var d=Dialog(title,input,"Continue","Cancel");d.MinHeight=190;d.Height=210;
            d.Loaded+=(s,e)=>{input.Focus();input.SelectAll();};
            return d.ShowDialog()==true&&!string.IsNullOrWhiteSpace(input.Text)?input.Text:null;
        }
        bool Review(List<Change> changes,string local,string remote){
            int up=changes.Count(x=>!x.Hold&&x.ToDevice),down=changes.Count(x=>!x.Hold&&!x.ToDevice);
            if(changes.Count==0)return false;
            string text="PC    "+local+"\nHandheld    "+remote+"\n\n"+down+" to PC     "+up+" to handheld     "+
                changes.Count(c=>c.Old!=null&&!c.Hold)+" replacements     "+changes.Count(c=>c.Hold)+" held\n\n"+
                "Only listed copies will run. Replacements save the previous copy in .knulli-versions on this PC. No deletions are mirrored.\n\n"+
                string.Join("\n",changes.Select(c=>c.Summary));
            return Dialog("Review transfers",Reader(text),up+down>0?"Confirm copies":null, "Cancel").ShowDialog()==true&&up+down>0;
        }
        bool Help(bool license){
            const string guide=@"Unofficial Knulli Connector • Windows 1.0.0 Preview 1
Modified December 31, 2026. This Windows edition adapts the Mac app. Independent of KNULLI, Batocera and Anbernic. No warranty.

USB
Get the full Windows Platform-Tools folder from https://developer.android.com/tools/releases/platform-tools. Close games and sync tools. Set Device Settings → USB Mode → ADB and attach one awake handheld. Choose adb.exe from the trusted folder. Retry reconnects after a disconnect. ADB may start a local server and create host keys. Decline unexpected trust requests.

File Transfer
Double-click folders, then use an arrow or drag selected items between panes. The PC folder button chooses a new root. The device folder button switches mounted cards. Check the path before copying. A manual copy stops on name collisions. Ctrl+X and Ctrl+V move items on the same side. F2 renames. Delete moves items to .knulli-trash- names in the same directory. To recover, show hidden files, verify the item and rename it to an unused name. No automatic purge.

Backups
Save ZIP makes a read-only copy of visible saves over USB. Check the correct card first. Backup / Sync copies missing files in BOTH directions. Choose a different empty local folder for every handheld and card. Select Saves first. Review every change. When either side changes establishes a baseline before monitoring. Automatic triggers request review before copying. Quit from the tray to stop monitoring.

History
File sizes and timestamps within two seconds may hide changes. Check both clocks. Replacements require permission and save previous copies to .knulli-versions on the PC. Disable automatic sync before recovering. Copy the old file elsewhere and verify it on disposable storage. Cancel leaves completed files intact and can leave private partial files. Never restore from partial files.

Wi-Fi
Pair over USB only on a trusted network with SSH enabled. This adds a Windows public key granting administrator access. The private key and pinned host identity stay on this PC under %LOCALAPPDATA%\KnulliConnector. Review address changes over USB. Stop if the host key changes. To revoke access, compare the full key in the matching pair folder's id_ed25519.pub with the handheld's authorized_keys. Remove only that entry. Deleting PC settings leaves device access authorized.

Privacy and removal
The settings folder contains private paths, connection details and keys. Keep it out of shared folders and reports. Quit from the tray before updating or removing the extracted app. Keep your backups and history. Revoke Wi-Fi access before discarding any keys. Leave Windows security enabled.

OS and Shell
An OS restore point copies a boot image and available settings, never games or saves. Do not flash it as a disk image. Release checks query GitHub. Updates and rollback are manual. Shell opens an administrator session outside all file protections.

Report issues at https://github.com/KyleCoppola/unofficial-knulli-connector/issues. Keep private data, screenshots, addresses and filenames out of public reports.";
            var panel=new DockPanel();
            var reader=Reader((license?"Windows 1.0.0 Preview 1 • Modified December 31, 2026 from the Mac version. Independent project. No warranty.\n\n":guide+"\n\n")+Resource("ConnectorLicense.txt"));
            var search=new TextBox{Padding=new Thickness(7),Margin=new Thickness(0,0,0,9),ToolTip="Search this guide"};
            search.TextChanged+=(s,e)=>{int pos=reader.Text.IndexOf(search.Text,StringComparison.OrdinalIgnoreCase);if(pos>=0){
                reader.Select(pos,search.Text.Length);reader.ScrollToLine(reader.GetLineIndexFromCharacterIndex(pos));}};
            reader.IsInactiveSelectionHighlightEnabled=true;
            DockPanel.SetDock(search,Dock.Top);panel.Children.Add(search);panel.Children.Add(reader);
            var d=Dialog(license?"Non-commercial license":"Help and license",panel,license?"I agree":null,license?"Decline and exit":"Close");
            d.Height=Math.Min(680,SystemParameters.WorkArea.Height);return d.ShowDialog()==true;
        }
        void SetupSync(){
            var choices=UI<System.Windows.Controls.Primitives.UniformGrid>("Choices");
            for(int i=0;i<Folders.Length;i++){
                var c=new CheckBox{Content=Titles[i],Tag=Folders[i],IsChecked=Folders[i]=="saves"};
                choices.Children.Add(c);
                c.Click+=(s,e)=>{
                    if(c.IsChecked==true)foreach(CheckBox other in choices.Children)
                        if(other!=c&&((string)c.Tag==""||(string)other.Tag==""))other.IsChecked=false;
                    settings.Active.Include=choices.Children.Cast<CheckBox>().Where(x=>x.IsChecked==true).Select(x=>(string)x.Tag).ToArray();
                    baseline=null;SaveSettings();
                };
            }
            UI<CheckBox>("Replace").Click+=(s,e)=>{settings.Active.Replace=UI<CheckBox>("Replace").IsChecked==true;SaveSettings();};
            UI<CheckBox>("PreferWifi").IsChecked=settings.Wifi;
            UI<CheckBox>("PreferWifi").Click+=(s,e)=>{settings.Wifi=UI<CheckBox>("PreferWifi").IsChecked==true;SaveSettings();};
            UI<ComboBox>("Trigger").SelectionChanged+=(s,e)=>{if(loading)return;settings.Active.Trigger=UI<ComboBox>("Trigger").SelectedIndex;baseline=null;SaveSettings();};
            Click("ChooseBackup",()=>{
                if(device==null){Status("Connect first so the folder belongs to the correct handheld and card.");return;}
                var folder=PickFolder();if(folder==null)return;
                try{
                    if(!Backup.LocalDirectory(folder)||PcFiles.PrivateRoot(folder)||folder.Length>135)throw new IOException();
                    if(settings.Profiles.Any(p=>p.Key!=Scope&&string.Equals(p.Value.Folder,folder,StringComparison.OrdinalIgnoreCase)))
                        throw new IOException();
                    settings.Active.Folder=folder;Label("BackupPath").Text=folder;Label("BackupPath").ToolTip=folder;
                    baseline=null;SaveSettings();UpdateEnabled();Status("Backup folder selected. Start with Saves and review the transfer list.");
                }catch{Status("Choose a short, separate local folder on a fixed drive for each card.");}
            });
            Click("History",()=>{
                var folder=Path.Combine(settings.Backup,".knulli-versions");
                if(Directory.Exists(folder)&&Backup.LocalDirectory(folder))Process.Start(new ProcessStartInfo(folder){UseShellExecute=true});
                else Status("Version history is created before the first replacement.");
            });
            Click("RunSync",()=>Sync(false));
            Click("RestorePoint",()=>{
                if(!Confirm("Save an OS restore point?","This reads the boot image and settings over USB. Leave the handheld at the menu and keep this folder private.\n\n"+settings.Backup,"Save"))return;
                Job("Reading boot files…",async t=>{
                    string name=await Task.Run(()=>device.RestorePoint(settings.Backup,t,Progress),t);
                    Status("Verified "+name+". Do not flash it as a card image.");
                });
            });
            Click("Pair",()=>{
                string address=Prompt("Handheld Wi-Fi IPv4 address","");if(address==null)return;
                if(!Confirm("Grant this PC administrator access?","Use trusted Wi-Fi only. This adds or reauthorizes a Windows SSH public key on the USB handheld and pins its host key for "+address+
                    ". An existing authorization stays in place. To revoke access remove the matching authorized key on the handheld.","Pair over USB"))return;
                Job("Verifying the host key over USB…",async t=>{
                    string folder=await Task.Run(()=>device.Link.Pair(address,home,t,settings.Pair),t);
                    settings.Pair=folder;SaveSettings();
                    Status("Windows key authorized. Checking the pinned Wi-Fi connection…");
                    try{await Task.Run(()=>new Handheld(new Connection(folder),"/userdata",t),t);Status("Wi-Fi verified. Use Remote to switch.");}
                    catch{Status("The device key was added, but Wi-Fi verification failed. Check SSH, address and host identity.");}
                });
            });
            Click("Wifi",()=>Connect(true));
            Click("Notes",()=>Process.Start(new ProcessStartInfo("https://github.com/knulli-cfw/knulli-linux/releases"){UseShellExecute=true}));
            Click("Update",()=>Job("Checking GitHub for board-specific assets…",async t=>{
                Label("UpdateInfo").Text=await Updates(device.Board,device.Version,t);Status("Release check complete. Follow the KNULLI release instructions manually.");
            }));
        }
        static async Task<string> Updates(string board,string installed,CancellationToken token){
            var names=new List<string>();
            using(var http=new HttpClient(new HttpClientHandler{AllowAutoRedirect=false})){
                http.MaxResponseContentBufferSize=12000000;
                http.Timeout=TimeSpan.FromSeconds(20);
                http.DefaultRequestHeaders.UserAgent.ParseAdd("KnulliConnectorWindows/1.0");
                foreach(string repo in new[]{"knulli-linux","distribution"}){
                    using(var response=await http.GetAsync("https://api.github.com/repos/knulli-cfw/"+repo+"/releases?per_page=20",token)){
                        if(!response.IsSuccessStatusCode)continue;
                        var json=new JavaScriptSerializer{MaxJsonLength=12000000};
                        var releases=json.Deserialize<Release[]>(await response.Content.ReadAsStringAsync());
                        foreach(var r in releases.Where(r=>!r.draft&&!r.prerelease))
                            foreach(var asset in r.assets??new Asset[0])
                                if(BoardMatch(board,asset.name))names.Add(r.tag_name+"   •   "+asset.name);
                    }
                }
            }
            return "Installed   "+installed+"\n"+(names.Count==0?"No exact board match found. Review the release notes.":"Latest matching package   "+names.First()+". Check compatibility and release dates before installing.");
        }
        internal static bool BoardMatch(string board,string asset){
            string model=Regex.Split(board.ToLowerInvariant(),"[^a-z0-9]+").LastOrDefault(x=>x.StartsWith("rg")&&x.Any(char.IsDigit))??board.ToLowerInvariant();
            return model.Length>=3&&model!="knulli"&&Regex.IsMatch(asset,@"(?:^|[-_.])"+Regex.Escape(model)+@"(?![-_.](?:sp|h|v|plus|pro|2024)\b)(?:[-_.]|$)",RegexOptions.IgnoreCase)
                &&Regex.IsMatch(asset,@"(?:boot\.tar|\.img)(?:\.(?:gz|xz))?$",RegexOptions.IgnoreCase);
        }
        sealed class Release {public string tag_name{get;set;}public bool draft{get;set;}public bool prerelease{get;set;}public Asset[] assets{get;set;}}
        sealed class Asset {public string name{get;set;}}
        void Sync(bool monitor){
            if(device==null||!Directory.Exists(settings.Backup)||running!=null)return;
            var profile=settings.Active;
            if(profile.Include.Length==0){Status("Choose at least one folder to sync.");return;}
            Job("Comparing PC and handheld folders…",async t=>{
                var local=new PcFiles(profile.Folder);
                string scope=Scope;
                string marker=Path.Combine(local.Root,".knulli-device");
                if(File.Exists(marker)&&File.ReadAllText(marker)!=scope)throw new Stop("This folder belongs to a different device or card.");
                var pcFiles=new List<Item>();var deviceFiles=new List<Item>();
                await Task.Run(()=>{
                    foreach(string root in profile.Include){
                        if(!Folders.Contains(root))throw new Stop("Select a known folder.");
                        if(Directory.Exists(local.Full(root)))pcFiles.AddRange(local.List(root,true,t).Where(Syncable));
                        deviceFiles.AddRange(device.List(root,true,t).Where(Syncable));
                    }
                },t);
                string stamp=Connection.Id(string.Join("\n",pcFiles.Select(i=>"pc|"+i.Path+"|"+i.Size+"|"+i.Modified)
                    .Concat(deviceFiles.Select(i=>"device|"+i.Path+"|"+i.Size+"|"+i.Modified)).OrderBy(s=>s,StringComparer.Ordinal)));
                bool skip=monitor&&(baseline==null||baseline==stamp);baseline=stamp;
                if(skip){Status("Monitoring both folders. No copies requested.");return;}
                var plan=Transfers.Plan(pcFiles,deviceFiles,profile.Replace);
                if(plan.Count==0){Status("Folders match by size and timestamp. No copies needed.");return;}
                Show();
                if(!Review(plan,local.Root,device.Root)){Status("No changes applied. Review held conflicts separately.");return;}
                if(!File.Exists(marker))using(var s=new StreamWriter(new FileStream(marker,FileMode.CreateNew)))s.Write(scope);
                await Task.Run(()=>Transfers.Run(local,device,plan,scope,t,Progress),t);
                baseline=null;await RefreshBoth(t);
                Status("Verified "+plan.Count(x=>!x.Hold)+" copies. "+plan.Count(x=>x.Hold)+" held for review.");
            });
        }
        static bool Syncable(Item f){
            return !f.Path.StartsWith("OS Restore ",StringComparison.OrdinalIgnoreCase)&&
                !f.Path.StartsWith("Knulli-saves-",StringComparison.OrdinalIgnoreCase)&&
                !f.Path.StartsWith("saves/saves/",StringComparison.OrdinalIgnoreCase)&&
                !f.Path.StartsWith("saves/userdata/saves/",StringComparison.OrdinalIgnoreCase);
        }
        bool polling,lost;
        async void Poll(){
            if(polling||running!=null||!View.IsEnabled||device==null||!approved||(!settings.Wifi&&settings.Trigger==0))return;
            polling=true;
            try{
                var before=device;
                if(before.Link.Cable!=null){
                    try{await Task.Run(()=>before.Link.Cable.Check(CancellationToken.None));}
                    catch{
                        if(device==before&&running==null){
                            lost=true;
                            if(settings.Wifi&&Directory.Exists(settings.Pair)&&new Connection(settings.Pair).IdCode==before.Link.IdCode)Connect(true);
                            else if(File.Exists(settings.Adb)&&PcFiles.FileHash(settings.Adb,CancellationToken.None)==settings.AdbHash){
                                var found=await Task.Run(()=>new Usb(settings.Adb,CancellationToken.None));
                                if(device==before&&running==null&&found.DeviceId==before.Link.IdCode)
                                    Job("Reconnecting over USB…",async t=>await Attach(await Task.Run(()=>new Handheld(new Connection(found),before.Root,t),t),t));
                            }
                        }
                        return;
                    }
                    if(lost&&device==before&&running==null){lost=false;Connect(false);return;}
                }else if(settings.Wifi&&File.Exists(settings.Adb)&&PcFiles.FileHash(settings.Adb,CancellationToken.None)==settings.AdbHash){
                    Usb usb=null;
                    try{usb=await Task.Run(()=>new Usb(settings.Adb,CancellationToken.None));}catch(Stop){}
                    if(usb!=null&&usb.DeviceId==before.Link.IdCode&&device==before&&running==null){Connect(false);return;}
                }
                if(device==before&&running==null&&settings.Trigger==2)Sync(true);
            }catch{if(running==null)Status("Waiting for the paired handheld. Choose Retry to reconnect.");}
            finally{polling=false;}
        }
    }
}
