using System;
using System.IO;
using System.Linq;
using System.Threading;

namespace KnulliPreview {
    partial class Tests {
        static Item Fixture(string path,long size=5,long stamp=40){
            return new Item{Path=path,Size=size,Modified=stamp};
        }
        static void TransferChecks(string dir){
            var token=CancellationToken.None;
            var pc=new PcFiles(Directory.CreateDirectory(Path.Combine(dir,"pc")).FullName);
            var other=new PcFiles(Directory.CreateDirectory(Path.Combine(dir,"device")).FullName);
            var remote=Handheld.ParseList("saves","f\012\0100.25\0demo.srm\0d\00\0155.90\0gb\0",false);
            Check(remote.Count==2&&remote[0].Name=="demo.srm"&&remote[1].Folder&&remote[0].Modified==100);
            Reject(()=>Handheld.ParseList("","l\01\0100\0link\0",true));
            Reject(()=>Handheld.ParseList("","f\01\0100\0file",true));
            Reject(()=>Handheld.ParseList("","f\01\0100\0abc/file\0",false));
            foreach(string n in new[]{"../x","a/b/../../escape",".hidden","system/ssh/key","file:stream","a/CON","x\\bad","authorized_keys",
                "KnulliConnector/settings.json","sub/knulliconnector/pair-a/address","id_ed25519.pub","paired_host","id_ecdsa"})
                Reject(()=>pc.Full(n));
            foreach(string folder in new[]{"KnulliConnector/pair-a","sub/.ssh","ssh"})
                Reject(()=>new PcFiles(Directory.CreateDirectory(Path.Combine(dir,folder)).FullName));
            foreach(string ip in new[]{"127.0.0.1","1.2.3","1.2.3.4 -o","0.0.0.0","224.0.0.1","::1"})
                Reject(()=>Connection.Address(ip));
            Check(Connection.Address("192.0.2.1")=="192.0.2.1");
            Reject(()=>Transfers.CheckSpace(50,51,0));
            Reject(()=>Transfers.CheckSpace(50,38,20));
            Reject(()=>Transfers.CheckSpace(long.MaxValue,long.MaxValue,1));
            Transfers.CheckSpace(50,30,20);
            string appdata=Directory.CreateDirectory(Path.Combine(dir,"profiles")).FullName;
            Check(Connection.OnlyPair(appdata)=="");
            foreach(char c in "ab"){
                string pair=Directory.CreateDirectory(Path.Combine(appdata,"pair-"+new string(c,32))).FullName;
                File.WriteAllText(Path.Combine(pair,"verified"),"");
                Check(Connection.OnlyPair(appdata)==(c=='a'?pair:""));
                Reject(()=>new Connection(pair));
            }
            Check(Handheld.Q("bob's $data")=="'bob'\\''s $data'");
            Check(Transfers.Plan(new[]{Fixture("a")},new[]{Fixture("a",5,41)},false).Count==0);
            Check(Transfers.Plan(new[]{Fixture("a")},new[]{Fixture("a",6,41)},true).Single().Hold);
            Check(Transfers.Plan(new[]{Fixture("a")},new[]{Fixture("a",6,51)},false).Single().Hold);
            Check(!Transfers.Plan(new[]{Fixture("a")},new[]{Fixture("a",6,51)},true).Single().ToDevice);
            Check(Transfers.Plan(new[]{Fixture("a",6,80)},new[]{Fixture("a")},true).Single().ToDevice);
            Reject(()=>Transfers.Plan(new[]{Fixture("a/x")},new[]{Fixture("A/y")},true));
            Reject(()=>Transfers.Plan(new[]{Fixture("é")},new[]{Fixture("e\u0301")},false));
            Reject(()=>Transfers.Plan(new[]{Fixture("roms")},new[]{new Item{Path="roms",Folder=true}},true));
            pc.Ensure("saves/gb",token);
            other.Ensure("saves/gba",token);
            string one="saves/gb/Slot 1.srm",two="saves/gba/Game.sav";
            File.WriteAllBytes(pc.Full(one),Payload);
            File.WriteAllText(other.Full(two),"Synthetic data");
            File.WriteAllText(Path.Combine(pc.Root,".hidden"),"private");
            Func<System.Collections.Generic.List<Change>> plan=()=>Transfers.Plan(pc.List("",true,token),other.List("",true,token),true);
            var initial=plan();
            Check(initial.Count==2&&initial.Count(x=>x.ToDevice)==1);
            Transfers.Run(pc,other,initial,"test",token,(s,i)=>{});
            Check(plan().Count==0&&File.ReadAllBytes(other.Full(one)).SequenceEqual(Payload));
            Check(!File.Exists(Path.Combine(other.Root,".hidden")));
            File.WriteAllText(other.Full(one),"replacement");
            File.SetLastWriteTimeUtc(other.Full(one),DateTime.UtcNow.AddSeconds(10));
            var next=plan();Check(next.Count==1&&next[0].Old!=null&&!next[0].ToDevice);
            Transfers.Run(pc,other,next,"test",token,(s,i)=>{});
            Check(File.ReadAllText(pc.Full(one))=="replacement");
            Check(File.ReadAllBytes(Directory.GetFiles(Path.Combine(pc.Root,".knulli-versions"),"*.srm",SearchOption.AllDirectories).Single()).SequenceEqual(Payload));
            Reject(()=>Transfers.Run(pc,other,next,"test",token,(s,i)=>{}));
            Reject(()=>Transfers.Manual(pc,other,"",pc.List("",false,token),token));
            pc.Make("incoming",token);
            var batch=Transfers.Manual(other,pc,"incoming",other.List("",false,token),token);
            Transfers.Run(pc,other,batch,"test",token,(s,i)=>{});
            Check(File.ReadAllText(pc.Full("incoming/"+two))=="Synthetic data");
            pc.Move("incoming","archive",token);
            Check(Directory.Exists(pc.Full("archive")));
            pc.Trash("archive",token);
            Check(!Directory.Exists(pc.Full("archive"))&&Directory.GetDirectories(pc.Root,".knulli-trash-*").Length==1);
        }
    }
}
