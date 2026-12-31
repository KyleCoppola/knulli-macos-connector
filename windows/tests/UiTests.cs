// Windows-only QA. The child process is a copy of this test executable and never calls ADB.
using System;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows.Forms;

namespace KnulliPreview {
    partial class Tests {
        const string Extra="saves/gb/Slot 1.srm";
        const string Special="saves/gba/Weekend $1 & (2).sav";

        static int SimulatedAdb(string[] args) {
            if(args.SequenceEqual(new[]{"-d","get-serialno"})){Console.WriteLine("TEST");return 0;}
            if(args.SequenceEqual(new[]{"devices","-l"})){Console.WriteLine("List of devices attached\nTEST device transport_id:5");return 0;}
            if(args.Length!=4 || args[0]!="-t" || args[1]!="5" || args[2]!="shell")return 2;
            string script=args[3], text=null;
            if(script.Contains("base64 < 'saves/slow'")){Thread.Sleep(30000);return 1;}
            if(script.Contains("base64 < 'saves/disconnected'")){Console.Write("AQID");return 0;}
            if(script.Contains("printf 'ROOTS") && script.Contains("\"$d/saves\""))
                text="ROOTS\0/userdata\01:2\0/media/Card\03:4\0DONE\0";
            else if(script.Contains("cd '/userdata'") && script.Contains("test ! -L saves")) {
                if(script.Contains("-exec sha256sum"))text=Listing(Name,Extra,Special);
                else if(script.Contains("find saves"))text="BEGIN\0FILES\0"+Name+"\0"+Extra+"\0"+Special+"\0DONE\0";
                else if(!script.Contains(@"base64 < 'saves/sample/Alice'\''s Test + ①.dat'") &&
                        !script.Contains("base64 < '"+Extra+"'") && !script.Contains("base64 < '"+Special+"'"))return 3;
            }else return 4;
            var encoded=Convert.ToBase64String(text==null?Payload:Backup.UTF8.GetBytes(text));
            Console.Write(encoded+"\r\r\n!");
            return 0;
        }
        static void CheckDocument(Window form,string name,string expected){
            bool shown=false;
            using(var timer=new System.Windows.Forms.Timer{Interval=60}){
                timer.Tick+=(s,e)=>{
                    var dialog=Form.ActiveForm;
                    if(dialog==null || dialog==form)dialog=Application.OpenForms.Cast<Form>().FirstOrDefault(f=>f!=form);
                    if(dialog==null)return;
                    timer.Stop();
                    shown=dialog.Controls.OfType<TextBox>().Any(t=>t.ReadOnly&&t.Text.Contains(expected));
                    dialog.Close();
                };
                timer.Start();
                ((Button)form.Controls.Find(name,true).Single()).PerformClick();
                Check(shown);
            }
        }
        static void NativeChecks(string dir) {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            string adb=Path.Combine(Directory.CreateDirectory(Path.Combine(dir,"USB fixture")).FullName,"adb.exe");
            File.Copy(Application.ExecutablePath,adb);
            var token=CancellationToken.None;
            var usb=new Usb(adb,token);
            Check(usb.Roots.Count()==2&&usb.Root==null);
            Reject(()=>usb.ChooseRoot("/mnt/Unknown"));
            Reject(()=>usb.Inventory(token));
            usb.ChooseRoot("/userdata");
            var names=usb.Preview(token);
            Check(names.Length==3 && names.Contains(Name));
            Reject(()=>usb.Read("saves/disconnected",Stream.Null,token));
            using(var cancel=new CancellationTokenSource(250)){
                try{usb.Read("saves/slow",Stream.Null,cancel.Token);throw new Exception("Expected USB cancellation");}
                catch(OperationCanceledException){Check(cancel.IsCancellationRequested);}
            }
            var zip=Backup.Run(usb,dir,token,(s,n)=>{});
            using(var input=File.OpenRead(zip)){
                Backup.Verify(input,Backup.Parse(Listing(Name,Extra,Special)),token);
                Check(true);
            }
            var extracted=Path.Combine(dir,"expanded");
            System.IO.Compression.ZipFile.ExtractToDirectory(zip,extracted);
            foreach(var name in names)
                Check(File.ReadAllBytes(Path.Combine(extracted,name)).SequenceEqual(Payload));
            using(var form=new Window()){
                form.Show();
                Application.DoEvents();
                Func<string,Control> get=name=>form.Controls.Find(name,true).Single();
                var agree=(CheckBox)get("agree");
                Check(get("pick").Enabled&&!get("backup").Enabled&&!get("connect").Enabled&&!get("cancel").Enabled);
                if(Environment.UserInteractive){
                    Check(form.SelectNextControl(get("pick"),true,true,true,true)&&agree.Focused);
                    CheckDocument(form,"help","Platform-Tools");
                    CheckDocument(form,"license","Non-Commercial License");
                } else Console.WriteLine("Noninteractive session. Skipping focus and modal dialog checks.");
                agree.Checked=true;
                Check(!get("connect").Enabled);
                form.SelectTool(Path.Combine(dir,"missing.exe"));
                Check(!get("connect").Enabled);
                agree.Checked=false;
                form.SelectTool(adb);
                Check(!get("connect").Enabled);
                agree.Checked=true;
                Check(get("connect").Enabled&&!get("backup").Enabled);
                form.DisplayDevice(usb);
                var roots=(ComboBox)get("roots");
                Check(roots.SelectedIndex==-1&&!get("browse").Enabled);
                roots.SelectedIndex=0;
                Check(get("browse").Enabled&&!get("backup").Enabled);
                form.DisplayFiles(names);
                Check(get("backup").Enabled);
                ((TreeView)get("files")).ExpandAll();
                Application.DoEvents();
                string screenshot=Environment.GetEnvironmentVariable("KNULLI_TEST_PREVIEW");
                if(!string.IsNullOrEmpty(screenshot)){
                    using(var bmp=new Bitmap(form.Width,form.Height)){
                        form.DrawToBitmap(bmp,new Rectangle(Point.Empty,form.Size));
                        using(var stream=new FileStream(screenshot,FileMode.CreateNew))
                            bmp.Save(stream,System.Drawing.Imaging.ImageFormat.Png);
                    }
                }
                roots.SelectedIndex=1;
                Check(((TreeView)get("files")).Nodes.Count==0&&!get("backup").Enabled);
                agree.Checked=false;
                Check(roots.Items.Count==0&&!get("connect").Enabled);
                form.Close();
                Check(!form.Visible);
            }
            DesktopChecks();
        }
        static void DesktopChecks(){
            var model=new Desktop(true);
            var frame=model.View;
            frame.Width=1250;frame.Height=798;frame.Show();
            Check(!model.UI<System.Windows.Controls.Button>("Upload").IsEnabled);
            Check(!model.UI<System.Windows.Controls.Button>("Shell").IsEnabled);
            foreach(string command in new[]{"RunSync","SaveZip","Pair","DeviceDelete","RestorePoint"})
                Check(!model.UI<System.Windows.Controls.Button>(command).IsEnabled);
            Check(model.UI<System.Windows.Controls.ComboBox>("Trigger").SelectedIndex==0);
            Check(model.UI<System.Windows.Controls.CheckBox>("Replace").IsChecked!=true);
            Check(model.UI<System.Windows.Controls.CheckBox>("PreferWifi").IsChecked!=true);
            var choices=model.UI<System.Windows.Controls.Primitives.UniformGrid>("Choices");
            Check((string)choices.Children.OfType<System.Windows.Controls.CheckBox>().Single(c=>c.IsChecked==true).Tag=="saves");
            if(Environment.UserInteractive){
                bool guide=false;
                frame.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.ApplicationIdle,new Action(()=>{
                    var dialog=frame.OwnedWindows.Cast<System.Windows.Window>().Single();
                    try{
                        var panel=(System.Windows.Controls.DockPanel)dialog.Content;
                        var boxes=panel.Children.OfType<System.Windows.Controls.DockPanel>().Single()
                            .Children.OfType<System.Windows.Controls.TextBox>().ToArray();
                        boxes[0].Text="administrator access";
                        guide=boxes[1].IsReadOnly&&boxes[1].SelectedText=="administrator access"&&
                            boxes[1].Text.Contains("1.0.0 Preview 1")&&boxes[1].Text.Contains("Non-Commercial License");
                    }finally{dialog.Close();}
                }));
                model.UI<System.Windows.Controls.Button>("Help").RaiseEvent(new System.Windows.RoutedEventArgs(System.Windows.Controls.Button.ClickEvent));
                Check(guide);
            }
            frame.Width=frame.MinWidth;frame.Height=frame.MinHeight;frame.UpdateLayout();
            foreach(string name in new[]{"Help","Adb","SaveZip","Remote","SyncTab","TransferTab"}){
                var button=model.UI<System.Windows.Controls.Button>(name);
                var pos=button.TranslatePoint(new System.Windows.Point(),frame);
                Check(button.IsVisible&&button.ActualWidth>0&&pos.X>=0&&pos.Y>=0&&
                      pos.X+button.ActualWidth<=frame.ActualWidth&&pos.Y+button.ActualHeight<=frame.ActualHeight);
            }
            frame.Width=1250;frame.Height=798;
            var sample=new[]{"gb","gbc","gba","nes","snes"}.Select(x=>new Item{Path=x,Folder=true,Modified=1767225600}).ToList();
            model.Header("RG34XX","Gladiator II","Single SD card","USB","/userdata","40 GB free");
            model.Render(true,sample.Where(x=>x.Name!="gba").ToList());model.Render(false,sample);
            model.UI<System.Windows.Controls.TextBlock>("PcPath").Text=@"Example PC   •   Backups\saves";
            model.UI<System.Windows.Controls.TextBlock>("DevicePath").Text="/userdata/saves";
            model.UI<System.Windows.Controls.ListBox>("DeviceList").SelectedIndex=1;
            model.UI<System.Windows.Controls.Button>("Download").IsEnabled=true;
            model.Highlight("saves");
            model.UI<System.Windows.Controls.TextBlock>("Status").Text="1 folder selected. Use the left arrow to copy to this PC.";
            foreach(string control in new[]{"DeviceNew","DeviceRename","DeviceDelete","DeviceReload","DeviceUp","DeviceFolder","PcReload","PcUp","PcNew","SaveZip","Shell"})
                model.UI<System.Windows.Controls.Button>(control).IsEnabled=true;
            Check(Desktop.BoardMatch("rg34xx","knulli-h700-rg34xx-20261010.img.gz"));
            Check(!Desktop.BoardMatch("rg34xx","knulli-h700-rg34xx-sp-20261010.img.gz"));
            string screenshot=Environment.GetEnvironmentVariable("KNULLI_TEST_PREVIEW");
            foreach(string mode in new[]{"Transfer","Sync"}){
                model.UI<System.Windows.Controls.Button>(mode+"Tab").RaiseEvent(new System.Windows.RoutedEventArgs(System.Windows.Controls.Button.ClickEvent));
                frame.UpdateLayout();
                var element=(System.Windows.FrameworkElement)frame.Content;
                Check(model.UI<System.Windows.Controls.Grid>("BrowserPage").IsVisible==(mode=="Transfer"));
                if(!string.IsNullOrEmpty(screenshot)){
                    var bmp=new System.Windows.Media.Imaging.RenderTargetBitmap((int)element.ActualWidth,(int)element.ActualHeight,96,96,System.Windows.Media.PixelFormats.Pbgra32);
                    bmp.Render(element);
                    var encoder=new System.Windows.Media.Imaging.PngBitmapEncoder();
                    encoder.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(bmp));
                    using(var stream=new FileStream(screenshot+"."+mode+".png",FileMode.CreateNew))encoder.Save(stream);
                }
            }
            frame.Close();
        }
    }
}
