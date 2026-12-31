// Offline fixtures only. No handheld, user settings or real save files are used.
using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Threading;

namespace KnulliPreview {
    partial class Tests {
        const string Name="saves/sample/Alice's Test + ①.dat";
        static readonly byte[] Payload={0,1,127,255,10,13,254,26};
        static string Row(string name){return Backup.Hash(new MemoryStream(Payload),CancellationToken.None)+"  "+name+"\n";}
        static string Listing(params string[] names){
            return "BEGIN\0FILES\0"+string.Concat(names.Select(n=>n+"\0"))+"HASHES\0"+string.Concat(names.Select(Row))+"END\n\0";
        }
        sealed class Fake : ISource {
            readonly string mode;
            int scans;
            public Fake(string mode){this.mode=mode;}
            public string Inventory(CancellationToken token){
                if(++scans>1 && mode=="changed")return Listing(Name,"saves/new.dat");
                return Listing(Name,"saves/sample/archive part 2.dat");
            }
            public void Read(string name,Stream stream,CancellationToken token){
                if(mode=="disconnect") throw new IOException();
                stream.Write(Payload,0,mode=="corrupt"?2:Payload.Length);
                if(mode=="cancel") throw new OperationCanceledException();
            }
        }
        static int passed=0;
        static void Check(bool ok,[System.Runtime.CompilerServices.CallerLineNumber] int line=0){
            if(!ok)throw new Exception("Test failed at "+(passed+1)+" on line "+line);
            passed++;
        }
        static void Reject(Action action){try{action();}catch(Stop){passed++;return;}throw new Exception("Unexpected acceptance at "+(passed+1));}
        static byte[] Decode(string payload,long limit=65536) {
            using(var output=new MemoryStream()){
                Usb.Decode(new MemoryStream(Encoding.ASCII.GetBytes(payload)),output,limit,CancellationToken.None);
                return output.ToArray();
            }
        }
        [STAThread] static int Main(string[] args){
#if NET48
            if(args.Length>0)return SimulatedAdb(args);
#endif
            var token=CancellationToken.None;
            foreach(string s in new[]{"saves/../x","saves/a:b","saves/a?b","/saves/x","saves/CON.dat","saves/LpT2","saves/COM¹.zip","saves/.hidden/x","saves/dir\\abc","saves/a/","saves/saves/a","saves/userdata/saves/a","saves/a ","saves/a.","saves/a\nb","saves/\"x","saves//abc","saves/\u202ex","saves/"+new string('x',204)})Reject(()=>Backup.Parse(Listing(s)));
            foreach(var bad in new[]{Listing(),Listing(Name,Name),Listing("saves/X","saves/x"),Listing("saves/X/a","saves/x/b"),Listing("saves/x","saves/x/y"),Listing("saves/é","saves/e\u0301"),Listing(Name).Replace("END",""),Listing(Name).Replace("FILES","saves/link\0FILES"),Listing(Name).Replace("HASHES",""),Listing(Name).Replace(Row(Name),""),Listing(Name).Replace(Row(Name),Row("saves/other")),Listing(Name)+"extra","",Listing(Name).Replace("HASHES\0","HASHES\0\n")})Reject(()=>Backup.Parse(bad));
            Check(Backup.Parse(Listing(Name)).ContainsKey(Name));
            Check(Backup.Parse(Listing("saves/gb/saves/x")).Count==1);
            Check(Usb.Command("/userdata","1:2",Name).Contains(@"base64 < 'saves/sample/Alice'\''s Test + ①.dat'"));
            Reject(()=>Usb.Command("/userdata","1:2","saves/../x"));
            var sample="List of devices attached\r\nDEMO  device product:demo transport_id:42\r\n\r\n";
            Check(Usb.Select("DEMO",sample)=="42");
            foreach(var bad in new[]{sample+sample,sample.Replace("device product","offline product"),sample.Replace("device product","unauthorized product"),sample.Replace("42","0"),sample.Replace("42","42;"),sample.Replace("DEMO","OTHER"),""})Reject(()=>Usb.Select("DEMO",bad));
            Reject(()=>Usb.Select("DEMO",sample.Replace("42","42 transport_id:bad")));
            Check(Usb.ParseRoots("ROOTS\0/userdata\01:2\0/media/A\01:2\0/mnt/Card Two\03:4\0DONE\0").Count==2);
            foreach(var bad in new[]{"","ROOTS\0DONE\0","ROOTS\0/userdata\0bad\0DONE\0",
                "ROOTS\0/userdata\01:2\0","ROOTS\0/userdata\01:2\0/userdata\03:4\0DONE\0"})
                Reject(()=>Usb.ParseRoots(bad));
            foreach(var root in new[]{"/","/boot","/media/..","/mnt/.hidden","/mnt/SD/dir","/media/bad'","/media/$(echo bad)","/userdata/../other"})
                Reject(()=>Usb.Command(root,"1:2",Name));
            Reject(()=>Usb.Command("/userdata","1:2;echo",Name));
            Check(Usb.Command("/media/Card A","1:2","saves/$x; $(hello) & 'test'.txt")
                .EndsWith(@"base64 < 'saves/$x; $(hello) & '\''test'\''.txt' && printf '!'" + "\""));
            Check(Backup.Preview("BEGIN\0FILES\0"+Name+"\0DONE\0").Single()==Name);
            Check(Backup.Preview("BEGIN\0FILES\0DONE\0").Length==0);
            Reject(()=>Backup.Preview("BEGIN\0FILES\0"+Name+"\0"));
            Reject(()=>Backup.Preview("BEGIN\0saves/link\0FILES\0DONE\0"));
            Reject(()=>Backup.Preview("BEGIN\0FILES\0saves/X\0saves/x\0DONE\0"));
            var large=Enumerable.Range(0,65536).Select(i=>(byte)i).ToArray();
            Check(Decode(Convert.ToBase64String(large,Base64FormattingOptions.InsertLineBreaks).Replace("\n","\r\n")+"!").SequenceEqual(large));
            Check(Decode("!").Length==0);
            foreach(var bad in new[]{"","AQ==","@@@!","A!","AA A=!","AAA=!!","AQ==AA==!","!\r","!!"})
                Reject(()=>Decode(bad));
            Reject(()=>Decode("AQID!",2));
            Check(!Backup.LocalDirectory(@"\\server\share"));
            Check(!Backup.LocalDirectory(@"relative\folder"));
            Check(!Backup.LocalDirectory(@"C:relative"));
            var dir=Directory.CreateDirectory(Path.Combine(Path.GetTempPath(),"connector-fixture-"+Guid.NewGuid().ToString("N"))).FullName;
            string path=Backup.Run(new Fake("ok"),dir,token,(s,n)=>{});
            var bytes=File.ReadAllBytes(path);
            using(var archive=ZipFile.OpenRead(path)){
                Check(archive.Entries.Count==2);
                Check(archive.GetEntry(Name)!=null);
                using(var e=archive.GetEntry(Name).Open()){
                    using(var ms=new MemoryStream()){e.CopyTo(ms);Check(ms.ToArray().SequenceEqual(Payload));}
                }
            }
            Reject(()=>Backup.Verify(new MemoryStream(bytes),Backup.Parse(Listing("saves/wrong.dat")),token));
            foreach(string m in new[]{"changed","corrupt","disconnect","cancel"}){
                try{Backup.Run(new Fake(m),dir,token,(s,n)=>{});throw new Exception("Expected failure");}
                catch(Stop){Check(m=="changed"||m=="corrupt");}
                catch(IOException){Check(m=="disconnect");}
                catch(OperationCanceledException){Check(m=="cancel");}
                Check(Directory.GetFiles(dir,"*.zip").Length==1);
                Check(File.ReadAllBytes(path).SequenceEqual(bytes));
            }
            var other=Backup.Run(new Fake("ok"),dir,token,(s,n)=>{});
            Check(other!=path&&File.Exists(other)&&File.ReadAllBytes(path).SequenceEqual(bytes));
            using(var cancel=new CancellationTokenSource()){
                cancel.Cancel();
                try{Backup.Run(new Fake("ok"),dir,cancel.Token,(s,n)=>{});throw new Exception("Expected cancellation");}
                catch(OperationCanceledException){passed++;}
            }
            Check(Directory.GetFiles(dir,"*.partial").Length==4);
            Reject(()=>Backup.Run(new Fake("ok"),Path.Combine(dir,"missing"),token,(s,n)=>{}));
            using(var cancel=new CancellationTokenSource()){
                try{Backup.Run(new Fake("ok"),dir,cancel.Token,(s,n)=>{if(n==95)cancel.Cancel();});throw new Exception("Expected late cancellation");}
                catch(OperationCanceledException){Check(Directory.GetFiles(dir,"*.zip").Length==2);}
            }
            TransferChecks(dir);
#if NET48
            NativeChecks(dir);
#endif
            Console.WriteLine(passed+" checks passed, 0 failed. Only synthetic data was used.");
            return 0;
        }
    }
}
