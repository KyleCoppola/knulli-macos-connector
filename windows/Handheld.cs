using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;

namespace KnulliPreview {
    sealed class Handheld : Files {
        public readonly Connection Link;
        public string Board,Version,Storage,Free,CardId;
        public string[] Cards;
        readonly string anchor;
        public static string Q(string name){return "'"+name.Replace("'","'\\''")+"'";}
        public Handheld(Connection link,string root,CancellationToken token):base(root,true){
            if(root!="/userdata"&&!Regex.IsMatch(root,@"\A/(media|mnt)/[\p{L}\p{N}_-][\p{L}\p{N}._ -]{0,126}\z"))throw new Stop("Unsupported storage path.");
            Link=link;
            var details=link.Read("test -d "+Q(root)+" && test ! -L "+Q(root)+" && "+
                "(test -s /usr/share/batocera/batocera.version || test -s /usr/share/knulli/knulli.version) || exit 1; "+
                "stat -c '%d:%i' "+Q(root)+"; (cat /boot/boot/batocera.board || cat /usr/share/batocera/batocera.board || echo KNULLI) 2>/dev/null | head -n1; "+
                "(cat /usr/share/batocera/batocera.version || cat /usr/share/knulli/knulli.version) 2>/dev/null | head -n1; "+
                "mode=INTERNAL; for f in /boot/batocera-boot.conf /boot/boot/batocera-boot.conf; do if test -f \"$f\"; then "+
                "mode=$(awk -F= '/^;?sharedevice=/{split($2,x,\" \");print x[1];exit}' \"$f\"); break; fi; done; echo \"$mode\"; "+
                "df -k "+Q(root)+" | awk 'END{print $4}'; "+
                "for d in /media/* /mnt/*; do test -d \"$d\" && test ! -L \"$d\" || continue; "+
                "if test -d \"$d/saves\" || test -d \"$d/roms\" || test -d \"$d/bios\"; then "+
                "test \"$d\" -ef /userdata || printf '%s\\n' \"$d\"; fi; done; true",token).TrimEnd().Split('\n');
            if(details.Length<5||!Regex.IsMatch(details[0],@"\A\d+:\d+\z"))throw new Stop("Could not read handheld storage.");
            anchor=details[0];Board=Label(details[1]);Version=Label(details[2]);
            string volume=link.Read("dev=$(df -k "+Q(root)+" | awk 'END{print $1}'); "+
                "case \"$dev\" in /dev/*) blkid -s UUID -o value \"$dev\" 2>/dev/null || true;; *) true;; esac",token).Trim();
            CardId=Connection.Id(root+"\n"+volume+"\n"+Board);
            Storage=details[3]=="DEVICES"?"Split storage":details[3]=="INTERNAL"||details[3]==""?"Single SD card":
                details[3]=="NETWORK"||details[3]=="RAM"?"Custom storage":"Dual SD cards";
            long free;
            Free=long.TryParse(details[4],out free)?Item.Bytes(free*1024)+" free":"Space unavailable";
            Cards=new[]{"/userdata"}.Concat(details.Skip(5).Where(s=>Regex.IsMatch(s,@"\A/(media|mnt)/[\p{L}\p{N}_-][\p{L}\p{N}._ -]{0,126}\z"))).Distinct().ToArray();
            if(!Cards.Contains(root))throw new Stop("Selected card is no longer mounted.");
        }
        static string Label(string raw){return new string(raw.Where(c=>char.IsLetterOrDigit(c)||" ._-()".Contains(c)).Take(60).ToArray()).Trim();}
        string Abs(string name){if(name=="")return Root;Item.Validate(name);return Root+"/"+name;}
        string Guard(string name){
            string path=Abs(name),current="",checks="test $(stat -c '%d:%i' "+Q(Root)+") = "+anchor;
            foreach(string part in path.TrimStart('/').Split('/')){
                current+="/"+part;
                checks+=" && test ! -L "+Q(current);
            }
            if(checks.Length>2400)throw new Stop("The path is too deeply nested.");
            return checks;
        }
        void CheckWrite(string name,CancellationToken token) {
            Item.Validate(name);
            if(new[]{"system","saves","roms","bios"}.Contains(name,StringComparer.OrdinalIgnoreCase))
                throw new Stop("Top-level library folders are protected.");
            if(Link.Cable!=null)Link.Cable.Check(token);
        }
        public override List<Item> List(string folder,bool recursive,CancellationToken token){
            string cmd=Guard(folder)+" && cd "+Q(Abs(folder))+" && find . -mindepth 1 "+(recursive?"":"-maxdepth 1 ")+
                @"\( -name '.*' -o -iname 'ssh' -o -iname 'authorized_keys' -o -iname 'knulli-connector' \) -prune -o -printf '%y\000%s\000%T@\000%P\000'";
            return ParseList(folder,Link.Read(cmd,token),recursive);
        }
        internal static List<Item> ParseList(string folder,string text,bool recursive) {
            var rows=text.Split('\0');
            if(rows.Length%4!=1||rows.Last()!="")throw new Stop("Incomplete directory list.");
            var result=new List<Item>();
            for(int i=0;i<rows.Length-1;i+=4){
                string name=rows[i+3],path=Item.Join(folder,name);
                if(Item.Private(path))continue;
                if(name==""||(!recursive&&name.Contains("/")))throw new Stop("Unexpected directory entry.");
                long bytes;double seconds;
                if(!long.TryParse(rows[i+1],out bytes)||bytes<0||
                    !double.TryParse(rows[i+2],NumberStyles.Float,CultureInfo.InvariantCulture,out seconds)||double.IsNaN(seconds)||seconds<0||seconds>253402300799)
                    throw new Stop("Invalid file metadata.");
                bool blocked=rows[i]!="f"&&rows[i]!="d";
                try{Item.Validate(path);}catch(Stop){blocked=true;}
                if(recursive&&blocked)throw new Stop("Folder contains a link or unsupported name.");
                result.Add(new Item{Path=path,Size=bytes,Modified=(long)seconds,Folder=rows[i]=="d",Blocked=blocked});
            }
            return result;
        }
        static string Digest(string result){
            var digest=result.Split(' ')[0];
            if(!Regex.IsMatch(digest,@"\A[a-f0-9]{64}\z"))throw new Stop("Could not read the file checksum.");
            return digest;
        }
        public override string Hash(string path,CancellationToken token){
            return Digest(Link.Read(Guard(path)+" && sha256sum "+Q(Abs(path)),token));
        }
        public override void Export(string path,Stream output,CancellationToken token){
            Link.Fetch(Guard(path),Q(Abs(path)),output,token);
        }
        public override void Import(string local,string name,string digest,long modified,string previous,CancellationToken token){
            CheckWrite(name,token);
            string target=Q(Abs(name)),stage=Abs(Item.Parent(name))+"/.knulli-partial-"+Guid.NewGuid().ToString("N");
            string temp=Q(stage);
            string space=Link.Read(Guard(name)+" && test ! -e "+temp+" && test ! -L "+temp+
                " && df -Pk "+Q(Abs(Item.Parent(name)))+" | awk 'END{print $4}'",token);
            long kib;
            if(!long.TryParse(space.Trim(),out kib)||kib<0||kib>long.MaxValue/1024)throw new Stop("Could not verify free space on the handheld.");
            Transfers.CheckSpace(kib*1024,new FileInfo(local).Length,0);
            Link.Send(local,stage,token);
            if(Digest(Link.Read(Guard(name)+" && test ! -L "+temp+" && sha256sum "+temp,token))!=digest)
                throw new Stop("The staged upload did not match. The original is unchanged.");
            CheckWrite(name,token);
            string condition=previous==null?"test ! -e "+target:
                "test $(sha256sum "+target+" | cut -d' ' -f1) = "+Q(previous);
            Link.Read(Guard(name)+" && test ! -L "+temp+" && touch -d @"+modified.ToString(CultureInfo.InvariantCulture)+" "+temp+
                " && "+condition+" && mv "+(previous==null?"-nT ":"-T ")+temp+" "+target+" && test ! -e "+temp,token);
        }
        public override void Make(string name,CancellationToken token){
            Item.Validate(name);
            if(Link.Cable!=null)Link.Cable.Check(token);
            Link.Read(Guard(name)+" && mkdir "+Q(Abs(name)),token);
        }
        public override void Move(string from,string to,CancellationToken token) {
            CheckWrite(from,token);CheckWrite(to,token);
            Link.Read(Guard(from)+" && "+Guard(to)+" && test ! -e "+Q(Abs(to))+" && mv -nT "+Q(Abs(from))+" "+Q(Abs(to))+" && test ! -e "+Q(Abs(from)),token);
        }
        public override void Trash(string name,CancellationToken token){
            CheckWrite(name,token);
            string trash=Abs(Item.Parent(name))+"/.knulli-trash-"+Guid.NewGuid().ToString("N").Substring(0,10)+"-"+name.Split('/').Last();
            Link.Read(Guard(name)+" && mv -nT "+Q(Abs(name))+" "+Q(trash)+" && test ! -e "+Q(Abs(name)),token);
        }
        public string RestorePoint(string folder,CancellationToken token,Action<string,int> report){
            if(Link.Cable==null||!Backup.LocalDirectory(folder))throw new Stop("OS restore points require USB and a private local folder.");
            Link.Cable.Check(token);
            string label="OS Restore "+DateTime.Now.ToString("yyyy-MM-dd HHmmss")+" "+Board;
            string temp=Directory.CreateDirectory(Path.Combine(folder,".knulli-partial-"+Guid.NewGuid().ToString("N"))).FullName;
            var candidates=new[]{new[]{"/boot/boot/batocera","/boot/batocera"},new[]{"/boot/boot/batocera-boot.conf","/boot/batocera-boot.conf"},
                new[]{"/userdata/system/batocera.conf"},new[]{"/userdata/system/configs/emulationstation/es_settings.cfg"}};
            for(int i=0;i<candidates.Length;i++){
                string file=null;
                foreach(var p in candidates[i]){
                    if(Link.Read("if test -s "+Q(p)+" && test ! -L "+Q(p)+"; then printf yes; fi",token)=="yes"){file=p;break;}
                }
                if(file==null){if(i==0)throw new Stop("No supported boot image found.");continue;}
                report("Saving "+Path.GetFileName(file),i*25);
                string hash=Digest(Link.Read("sha256sum "+Q(file),token));
                string dest=Path.Combine(temp,Path.GetFileName(file));
                using(var stream=new FileStream(dest,FileMode.CreateNew,FileAccess.Write))
                    Link.Fetch("test ! -L "+Q(file),Q(file),stream,token);
                if(PcFiles.FileHash(dest,token)!=hash||Digest(Link.Read("sha256sum "+Q(file),token))!=hash)throw new Stop("OS backup verification failed.");
            }
            File.WriteAllText(Path.Combine(temp,"README.txt"),Board+" • "+Version+"\r\nBoot image and available settings only. Never flash as a card image. Games and saves are separate.");
            token.ThrowIfCancellationRequested();
            Directory.Move(temp,Path.Combine(folder,label));
            return label;
        }
    }
}
