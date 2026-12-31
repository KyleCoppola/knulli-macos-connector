// Windows USB preview, 2026-12-30. See LICENSE.txt for non-commercial terms.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace KnulliPreview {
    sealed class Stop : Exception { public Stop(string message) : base(message) {} }
    interface ISource {
        string Inventory(CancellationToken token);
        void Read(string name, Stream destination, CancellationToken token);
    }

    static class Backup {
        const string Unsafe = "Unsafe or conflicting filenames. No backup was finalized.";
        const string Incomplete = "The handheld did not return a complete list. Check the USB connection and save location.";
        const string Changed = "Verification failed or files changed. Close games and try again. Keep earlier copies.";
        static readonly Regex Reserved = new Regex(@"^(CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[0-9¹²³]|LPT[0-9¹²³]) *(?:\.|$)",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant);
        static readonly StringComparer WindowsNames = StringComparer.OrdinalIgnoreCase;
        public static readonly UTF8Encoding UTF8 = new UTF8Encoding(false,true);

        public static bool LocalDirectory(string path) {
            if(string.IsNullOrWhiteSpace(path)||!Regex.IsMatch(path,@"\A[A-Za-z]:\\")||
               Path.GetFullPath(path)!=path || new DriveInfo(Path.GetPathRoot(path)).DriveType!=DriveType.Fixed)
                return false;
            for(var d=new DirectoryInfo(path);d!=null;d=d.Parent)
                if(!d.Exists||(d.Attributes&FileAttributes.ReparsePoint)!=0)return false;
            return true;
        }

        public static void Validate(string file) {
            if (!file.StartsWith("saves/",StringComparison.Ordinal) || file.Length>205 ||
                file.StartsWith("saves/saves/",StringComparison.OrdinalIgnoreCase) ||
                file.StartsWith("saves/userdata/saves/",StringComparison.OrdinalIgnoreCase))
                throw new Stop(Unsafe);
            ValidateRelative(file);
        }
        public static void ValidateRelative(string file) {
            if(string.IsNullOrEmpty(file)||file.Length>1024)throw new Stop(Unsafe);
            foreach (string part in file.Split('/')) {
                if (part.Length==0 || part[0]=='.' || part.EndsWith(".",StringComparison.Ordinal) ||
                    part.Length>255 ||
                    part.EndsWith(" ",StringComparison.Ordinal) || Reserved.IsMatch(part) ||
                    part.IndexOfAny("<>:\"\\|?*".ToCharArray())>=0 ||
                    part.Any(c=>char.IsControl(c)||char.GetUnicodeCategory(c)==UnicodeCategory.Format))
                    throw new Stop(Unsafe);
            }
        }
        static HashSet<string> Names(IEnumerable<string> paths) {
            var names=new HashSet<string>(StringComparer.Ordinal);
            var spelling=new Dictionary<string,string>(WindowsNames);
            var folders=new HashSet<string>(WindowsNames);
            foreach(var name in paths) {
                Validate(name);
                if(!names.Add(name)) throw new Stop(Unsafe);
                string cumulative="";
                foreach(var part in name.Split('/')){
                    cumulative=cumulative==""?part:cumulative+"/"+part;
                    var key=cumulative.Normalize(NormalizationForm.FormC);
                    string old;
                    if(spelling.TryGetValue(key,out old) && old!=cumulative) throw new Stop(Unsafe);
                    spelling[key]=cumulative;
                    if(cumulative!=name) folders.Add(key);
                }
            }
            if(names.Any(n=>folders.Contains(n.Normalize(NormalizationForm.FormC)))) throw new Stop(Unsafe);
            return names;
        }
        public static string[] Preview(string data) {
            string[] chunks=data.Split('\0');
            if(chunks.Length<4 || chunks[0]!="BEGIN" || chunks[1]!="FILES" ||
               chunks[chunks.Length-2]!="DONE" || chunks.Last()!="")throw new Stop(Incomplete);
            return Names(chunks.Skip(2).Take(chunks.Length-4)).OrderBy(n=>n,WindowsNames).ToArray();
        }
        public static Dictionary<string,string> Parse(string data) {
            string[] chunks=data.Split('\0');
            if (chunks.Length<5 || chunks[0]!="BEGIN" || chunks[1]!="FILES" ||
                chunks[chunks.Length-1]!="" || !chunks[chunks.Length-2].EndsWith("END\n",StringComparison.Ordinal) ||
                chunks[chunks.Length-3]!="HASHES") throw new Stop(Incomplete);
            var names=Names(chunks.Skip(2).Take(chunks.Length-5));
            var result=new Dictionary<string,string>(StringComparer.Ordinal);
            string hashes=chunks[chunks.Length-2];
            hashes=hashes.Substring(0,hashes.Length-4);
            if(hashes.Length>0 && !hashes.EndsWith("\n",StringComparison.Ordinal)) throw new Stop(Incomplete);
            foreach(var line in hashes.Split('\n').TakeWhile(s=>s.Length>0)){
                if(!Regex.IsMatch(line,@"^[a-fA-F0-9]{64}  saves/")) throw new Stop(Incomplete);
                var name=line.Substring(66);
                if(!names.Contains(name) || result.ContainsKey(name)) throw new Stop(Incomplete);
                result.Add(name,line.Substring(0,64).ToLowerInvariant());
            }
            if(result.Count!=names.Count || hashes.Count(c=>c=='\n')!=names.Count) throw new Stop(Incomplete);
            if(result.Count==0) throw new Stop("No visible save files in this folder. Check which card is in use.");
            return result;
        }
        static bool Equal(Dictionary<string,string> a,Dictionary<string,string> b){
            return a.Count==b.Count && a.All(p=>b.ContainsKey(p.Key)&&b[p.Key]==p.Value);
        }
        public static string Hash(Stream input,CancellationToken token){
            using(var h=SHA256.Create()){
                var b=new byte[65536];int n;
                while((n=input.Read(b,0,b.Length))!=0){token.ThrowIfCancellationRequested();h.TransformBlock(b,0,n,b,0);}
                h.TransformFinalBlock(b,0,0);return BitConverter.ToString(h.Hash).Replace("-","").ToLowerInvariant();
            }
        }
        public static void Verify(Stream input,Dictionary<string,string> expected,CancellationToken token){
            using(var zip=new ZipArchive(input,ZipArchiveMode.Read,true,UTF8)){
                var seen=new HashSet<string>(StringComparer.Ordinal);
                if(zip.Entries.Count!=expected.Count)throw new Stop(Changed);
                foreach(var e in zip.Entries){
                    token.ThrowIfCancellationRequested();
                    if(!expected.ContainsKey(e.FullName)||!seen.Add(e.FullName))throw new Stop(Changed);
                    using(var s=e.Open())if(Hash(s,token)!=expected[e.FullName])throw new Stop(Changed);
                }
            }
        }
        public static string Run(ISource source,string folder,CancellationToken token,Action<string,int> report) {
            token.ThrowIfCancellationRequested();
            if(folder.Length>160||!LocalDirectory(folder))throw new Stop("Choose a short local folder on a fixed drive without links.");
            report("Reading save checksums…",0);
            var initial=Parse(source.Inventory(token));
            token.ThrowIfCancellationRequested();
            if(!LocalDirectory(folder))throw new Stop("The destination changed. Choose a folder again.");
            var file=Path.Combine(folder,"Knulli-saves-"+DateTime.UtcNow.ToString("yyyyMMdd-HHmmss",CultureInfo.InvariantCulture)+"Z-"+Guid.NewGuid().ToString("N").Substring(0,8)+".zip");
            var pending=file+".partial";
            using(var output=new FileStream(pending,FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None)){
                // .NET Framework sets ZIP language bit 11 only for its built-in UTF-8
                // encoding. The stricter decoder above is still used for device data.
                using(var zip=new ZipArchive(output,ZipArchiveMode.Create,true,Encoding.UTF8)){
                    int i=0;
                    foreach(var name in initial.Keys.OrderBy(s=>s,StringComparer.Ordinal)){
                        token.ThrowIfCancellationRequested();
                        report("Copying save "+(i+1)+" of "+initial.Count+"…",5+80*i/initial.Count);
                        using(var entry=zip.CreateEntry(name,CompressionLevel.Fastest).Open())
                            source.Read(name,entry,token);
                        i++;
                    }
                }
                output.Flush(true);output.Position=0;
                report("Checking every file in the ZIP…",88);
                Verify(output,initial,token);
                token.ThrowIfCancellationRequested();
                report("Confirming the original saves are unchanged…",95);
                if(!Equal(initial,Parse(source.Inventory(token))))throw new Stop(Changed);
            }
            token.ThrowIfCancellationRequested();
            File.Move(pending,file);
            report("Verified "+initial.Count+" files. Keep a second independent copy.",100);
            return file;
        }
    }
}
