using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;

namespace KnulliPreview {
    sealed class Item {
        public string Path {get;set;}
        public bool Folder {get;set;}
        public bool Blocked {get;set;}
        public long Size {get;set;}
        public long Modified {get;set;}
        public string Name { get { return Path.Split('/').Last(); } }
        public string Symbol { get { return Blocked?"\uE72E":Folder?"\uE8B7":"\uE8A5"; } }
        public string Info { get { return Blocked?"Protected":Folder?"Folder":Bytes(Size); } }
        public string Date {get {return Modified<=0?"":DateTimeOffset.FromUnixTimeSeconds(Modified).LocalDateTime.ToString("MMM d, yyyy  h:mm tt");}}
        public static string Bytes(long bytes) {
            double x=bytes;
            string[] units={"B","KB","MB","GB","TB"};
            int i=0;
            while(x>=1024&&i<units.Length-1){x/=1024;i++;}
            return x.ToString("0.#")+" "+units[i];
        }
        public static string Join(string path,string child){return path==""?child:path+"/"+child;}
        public static string Parent(string path){int i=path.LastIndexOf('/');return i<0?"":path.Substring(0,i);}
        public static string Key(string path){return path.Normalize(NormalizationForm.FormC).ToUpperInvariant();}
        public static bool Private(string path) {
            return path.Split('/').Any(p=>p.StartsWith(".",StringComparison.Ordinal)||
                new[]{"SSH","KNULLI-CONNECTOR","KNULLICONNECTOR","AUTHORIZED_KEYS","THUMBS.DB",
                    "ID_RSA","ID_ED25519","ID_ECDSA","ID_DSA","ID_RSA.PUB","ID_ED25519.PUB","PAIRED_HOST"}.Contains(p.ToUpperInvariant()));
        }
        public static void Validate(string path) {
            Backup.ValidateRelative(path);
            if(Private(path))throw new Stop("Hidden files and SSH state are protected.");
        }
        public bool Same(Item b){return b!=null && !Blocked && !b.Blocked && b.Path==Path && b.Size==Size && b.Modified==Modified && b.Folder==Folder;}
    }

    // All paths are relative to the selected endpoint. No caller passes arbitrary shell commands.
    abstract class Files {
        public readonly string Root;
        public readonly bool Remote;
        protected Files(string root,bool remote){Root=root;Remote=remote;}
        public abstract List<Item> List(string folder,bool recursive,CancellationToken token);
        public abstract string Hash(string path,CancellationToken token);
        public abstract void Export(string path,Stream output,CancellationToken token);
        public abstract void Import(string local,string name,string digest,long modified,string previous,CancellationToken token);
        public abstract void Make(string name,CancellationToken token);
        public abstract void Move(string from,string to,CancellationToken token);
        public abstract void Trash(string name,CancellationToken token);
        public Item Lookup(string path,CancellationToken token) {
            Item.Validate(path);
            var matches=List(Item.Parent(path),false,token).Where(f=>Item.Key(f.Path)==Item.Key(path)).ToList();
            if(matches.Count>1||matches.Any(i=>i.Path!=path||i.Blocked))throw new Stop("A protected or conflicting destination name was found.");
            return matches.SingleOrDefault();
        }
        public void Ensure(string path,CancellationToken token){
            if(path.Length==0)return;
            string current="";
            foreach(string part in path.Split('/')){
                token.ThrowIfCancellationRequested();
                current=Item.Join(current,part);
                var old=Lookup(current,token);
                if(old==null)Make(current,token);
                else if(!old.Folder)throw new Stop("A file blocks the destination folder.");
            }
        }
        public static void CopyBytes(Stream input,Stream output,CancellationToken token) {
            int n;var data=new byte[131072];
            while((n=input.Read(data,0,data.Length))>0){token.ThrowIfCancellationRequested();output.Write(data,0,n);}
        }
    }

    sealed class PcFiles : Files {
        internal static bool PrivateRoot(string root){
            return Path.GetFullPath(root).Split(Path.DirectorySeparatorChar).Any(name=>
                name.Equals("KnulliConnector",StringComparison.OrdinalIgnoreCase)||
                name.Equals(".ssh",StringComparison.OrdinalIgnoreCase)||
                name.Equals("ssh",StringComparison.OrdinalIgnoreCase));
        }
        public PcFiles(string root):base(System.IO.Path.GetFullPath(root),false){
            if(!Backup.LocalDirectory(Root)||PrivateRoot(Root))throw new Stop("Choose a local folder outside SSH and Connector settings, without links.");
        }
        public string Full(string path) {
            if(path=="")return Root;
            Item.Validate(path);
            string p=Root;
            foreach(string part in path.Split('/')){
                p=Path.Combine(p,part);
                if(p.Length>250)throw new Stop("Choose a shorter local path.");
                if((File.Exists(p)||Directory.Exists(p))&&(File.GetAttributes(p)&FileAttributes.ReparsePoint)!=0)
                    throw new Stop("Linked folders and files are protected.");
            }
            if(!Backup.LocalDirectory(Root))throw new Stop("The local folder changed.");
            return p;
        }
        public override List<Item> List(string folder,bool recursive,CancellationToken token) {
            var found=new List<Item>();
            var work=new Stack<string>();work.Push(folder);
            while(work.Count>0){
                string current=work.Pop();
                var dir=new DirectoryInfo(Full(current));
                if(!Backup.LocalDirectory(dir.FullName))throw new Stop("The local folder changed.");
                foreach(var f in dir.EnumerateFileSystemInfos()){
                    token.ThrowIfCancellationRequested();
                    if(Item.Private(f.Name)||(f.Attributes&(FileAttributes.Hidden|FileAttributes.System))!=0)continue;
                    bool sub=f is DirectoryInfo;
                    bool blocked=(f.Attributes&FileAttributes.ReparsePoint)!=0;
                    var path=Item.Join(current,f.Name);
                    try{Item.Validate(path);}catch(Stop){blocked=true;}
                    if(blocked&&recursive)throw new Stop("The folder contains a link or an unsupported file name.");
                    found.Add(new Item{Path=path,Folder=sub,Blocked=blocked,Size=sub||blocked?0:((FileInfo)f).Length,
                        Modified=new DateTimeOffset(f.LastWriteTimeUtc).ToUnixTimeSeconds()});
                    if(recursive&&sub)work.Push(path);
                }
            }
            return found;
        }
        public override string Hash(string path,CancellationToken token){return FileHash(Full(path),token);}
        public static string FileHash(string file,CancellationToken token){
            using(var stream=File.OpenRead(file))return Backup.Hash(stream,token);
        }
        public override void Export(string path,Stream output,CancellationToken token) {
            using(var s=File.OpenRead(Full(path)))CopyBytes(s,output,token);
        }
        public override void Import(string local,string name,string digest,long modified,string previous,CancellationToken token) {
            string dest=Full(name);
            if(!Backup.LocalDirectory(Path.GetDirectoryName(dest)))throw new Stop("Destination folder changed.");
            if(!Path.GetFileName(local).StartsWith(".knulli-partial-",StringComparison.Ordinal)||
               Path.GetDirectoryName(local)!=Path.GetDirectoryName(dest)){
                string stage=Path.Combine(Path.GetDirectoryName(dest),".knulli-partial-"+Guid.NewGuid().ToString("N"));
                File.Copy(local,stage,false);
                local=stage;
            }
            if(FileHash(local,token)!=digest)throw new Stop("Staged copy did not match.");
            File.SetLastWriteTimeUtc(local,DateTimeOffset.FromUnixTimeSeconds(modified).UtcDateTime);
            token.ThrowIfCancellationRequested();
            if(previous==null)File.Move(local,dest);
            else {
                if(Hash(name,token)!=previous)throw new Stop("A destination file changed after review.");
                token.ThrowIfCancellationRequested();
                File.Replace(local,dest,null);
            }
        }
        public override void Make(string name,CancellationToken token){
            token.ThrowIfCancellationRequested();
            var dest=Full(name);
            if(!Backup.LocalDirectory(Path.GetDirectoryName(dest))||File.Exists(dest)||Directory.Exists(dest))
                throw new Stop("Cannot create this folder. Check the name and location.");
            Directory.CreateDirectory(dest);
        }
        public override void Move(string from,string to,CancellationToken token){
            token.ThrowIfCancellationRequested();
            if(Directory.Exists(Full(from)))Directory.Move(Full(from),Full(to));
            else File.Move(Full(from),Full(to));
        }
        public override void Trash(string name,CancellationToken token) {
            token.ThrowIfCancellationRequested();
            string src=Full(name);
            string dest=Path.Combine(Path.GetDirectoryName(src),".knulli-trash-"+Guid.NewGuid().ToString("N").Substring(0,10)+"-"+Path.GetFileName(src));
            if(Directory.Exists(src))Directory.Move(src,dest);else File.Move(src,dest);
        }
    }

    sealed class Change {
        public Item File,Old;
        public bool ToDevice,Hold;
        public string Target;
        public string Summary { get { return (Hold?"Hold":ToDevice?"PC → handheld":"Handheld → PC")+
            (Old==null?"":Hold?"  •  conflict":"  •  replace older copy")+"     "+
            (File.Path==Target?Target:File.Path+" → "+Target)+"     "+File.Info; } }
    }

    static class Transfers {
        internal static void CheckSpace(long free,long incoming,long history){
            if(free<0||incoming<0||history<0||incoming>free||history>free-incoming)
                throw new Stop("Insufficient free space for this copy and its recovery history. Keep existing files and free space before retrying.");
        }
        static Dictionary<string,Item> Map(IEnumerable<Item> items,Dictionary<string,string> spellings) {
            var result=new Dictionary<string,Item>();
            foreach(var file in items){
                if(file.Blocked)throw new Stop("Resolve unsupported names or links first.");
                Item.Validate(file.Path);
                string path="";
                foreach(var part in file.Path.Split('/')) {
                    path=Item.Join(path,part);
                    string key=Item.Key(path);
                    string old;
                    if(spellings.TryGetValue(key,out old)&&old!=path)throw new Stop("Case or Unicode name conflict. No files copied.");
                    spellings[key]=path;
                }
                if(result.ContainsKey(file.Path))throw new Stop("Duplicate name. No files copied.");
                result.Add(file.Path,file);
            }
            return result;
        }
        public static List<Change> Plan(IEnumerable<Item> pc,IEnumerable<Item> device,bool replace) {
            var names=new Dictionary<string,string>();
            var a=Map(pc,names);var b=Map(device,names);
            var plan=new List<Change>();
            foreach(var key in a.Keys.Union(b.Keys).OrderBy(n=>n,StringComparer.Ordinal)){
                Item x,y;
                a.TryGetValue(key,out x);b.TryGetValue(key,out y);
                if(x!=null&&y!=null && x.Folder!=y.Folder)throw new Stop("A folder conflicts with a file.");
                if((x??y).Folder)continue;
                if(x!=null&&y!=null&&x.Size==y.Size&&Math.Abs(x.Modified-y.Modified)<=2)continue;
                bool up=y==null||(x!=null&&x.Modified>y.Modified);
                bool hold=x!=null&&y!=null&&(!replace||Math.Abs(x.Modified-y.Modified)<=2);
                plan.Add(new Change{File=up?x:y,Old=up?y:x,Target=key,ToDevice=up,Hold=hold});
            }
            return plan;
        }
        public static List<Change> Manual(Files src,Files dest,string folder,IEnumerable<Item> selected,CancellationToken token) {
            var plan=new List<Change>();
            var spellings=new Dictionary<string,string>();
            var existing=Map(dest.List(folder,false,token).Where(x=>!x.Blocked),spellings);
            foreach(var file in selected){
                string target=Item.Join(folder,file.Name);
                if(file.Blocked||existing.ContainsKey(target)||dest.Lookup(target,token)!=null)
                    throw new Stop("The destination already contains this name or the source is protected.");
                plan.Add(new Change{File=file,Target=target,ToDevice=dest.Remote});
                if(file.Folder){
                    foreach(var child in src.List(file.Path,true,token).OrderBy(x=>x.Path.Length)){
                        if(!child.Path.StartsWith(file.Path+"/",StringComparison.Ordinal))throw new Stop("Unexpected path.");
                        plan.Add(new Change{File=child,Target=target+child.Path.Substring(file.Path.Length),ToDevice=dest.Remote});
                    }
                }
            }
            Map(plan.Select(c=>new Item{Path=c.Target}),spellings);
            return plan;
        }
        public static void Run(PcFiles pc,Files device,List<Change> plan,string deviceId,CancellationToken token,Action<string,int> progress) {
            string run=DateTime.UtcNow.ToString("yyyyMMdd-HHmmss",CultureInfo.InvariantCulture)+"-"+Guid.NewGuid().ToString("N").Substring(0,8);
            var actions=plan.Where(c=>!c.Hold).ToArray();
            long downloads=actions.Where(c=>!c.File.Folder&&!c.ToDevice).Sum(c=>c.File.Size);
            long historyBytes=actions.Where(c=>c.Old!=null).Sum(c=>c.Old.Size);
            CheckSpace(new DriveInfo(Path.GetPathRoot(pc.Root)).AvailableFreeSpace,downloads,historyBytes);
            var made=new HashSet<string>();
            for(int i=0;i<actions.Length;i++){
                var job=actions[i];
                token.ThrowIfCancellationRequested();
                progress("Copying "+(i+1)+" of "+actions.Length+"   •   "+job.File.Name,100*i/actions.Length);
                Files src=job.ToDevice?pc:device,dst=job.ToDevice?device:pc;
                string name=job.File.Path,target=job.Target;
                Item.Validate(name);Item.Validate(target);
                if(!job.File.Same(src.Lookup(name,token)))throw new Stop("Source changed after review. Scan again.");
                string parent=Item.Parent(target);
                if(made.Add(job.ToDevice+"/"+parent))dst.Ensure(parent,token);
                var current=dst.Lookup(target,token);
                if(job.Old==null?current!=null:!job.Old.Same(current))throw new Stop("Destination changed after review. Scan again.");
                if(job.File.Folder){dst.Make(target,token);continue;}
                string digest=src.Hash(name,token),previous=null;
                if(job.Old!=null) {
                    previous=dst.Hash(target,token);
                    if(previous==digest)continue;
                    Backup.ValidateRelative(deviceId);
                    string history=pc.Root;
                    foreach(string part in new[]{".knulli-versions",deviceId,run}.Concat(parent.Split('/').Where(s=>s.Length>0))){
                        // Walk from the chosen root so an existing junction cannot redirect history.
                        history=Path.Combine(history,part);
                        Directory.CreateDirectory(history);
                        if(!Backup.LocalDirectory(history))throw new Stop("Choose an unlinked history folder.");
                    }
                    string copy=Path.Combine(history,job.Old.Name);
                    using(var output=new FileStream(copy,FileMode.CreateNew,FileAccess.Write))dst.Export(target,output,token);
                    if(PcFiles.FileHash(copy,token)!=previous)throw new Stop("Could not verify the recovery copy. Original left in place.");
                }
                string local;
                if(job.ToDevice)local=pc.Full(name);
                else {
                    local=Path.Combine(Path.GetDirectoryName(pc.Full(target)),".knulli-partial-"+Guid.NewGuid().ToString("N"));
                    using(var output=new FileStream(local,FileMode.CreateNew,FileAccess.Write))src.Export(name,output,token);
                }
                if(PcFiles.FileHash(local,token)!=digest || src.Hash(name,token)!=digest)
                    throw new Stop("The source changed or a transfer failed verification.");
                token.ThrowIfCancellationRequested();
                dst.Import(local,target,digest,job.File.Modified,previous,token);
                if(dst.Hash(target,token)!=digest)throw new Stop("Final verification failed. Keep both copies and check version history.");
            }
        }
    }
}
