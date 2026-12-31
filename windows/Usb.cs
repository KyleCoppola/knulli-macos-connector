// The device side is read-only. Never start ADB when the app opens.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;

namespace KnulliPreview {
    sealed partial class Usb : ISource {
        readonly string adb, transport, wired;
        readonly Dictionary<string,string> roots;
        public string Root { get; private set; }
        public IEnumerable<string> Roots { get { return roots.Keys.OrderBy(n => n == "/userdata" ? 0 : 1).ThenBy(n => n,StringComparer.Ordinal); } }
        const string Problem = "Connect one awake handheld in ADB mode. Check the USB data cable and Windows Platform-Tools.";
        const string Firmware = "(test -s /usr/share/batocera/batocera.version || test -s /usr/share/knulli/knulli.version)";
        // Only enumerate standard save directories. Never execute or source boot configuration.
        const string Probe = Firmware + @" && printf 'ROOTS\000' &&
            for d in /userdata /media/* /mnt/*; do
                test -d ""$d/saves"" && test ! -L ""$d"" && test ! -L ""$d/saves"" || continue;
                id=$(stat -c '%d:%i' ""$d/saves"") || exit 1;
                printf '%s\000%s\000' ""$d"" ""$id"";
            done && printf 'DONE\000'";
        const string ListFiles =
            @" && printf 'BEGIN\000' " +
            @"&& find saves -name '.*' -prune -o ! -type d ! -type f -print0 && printf 'FILES\000' " +
            @"&& find saves -name '.*' -prune -o -type f -print0";
        const string Scan = ListFiles + @" && printf 'HASHES\000' " +
            @"&& find saves -name '.*' -prune -o -type f -exec sha256sum {} + && printf 'END\n\000'";

        public Usb(string exe,CancellationToken token) {
            if(!Path.IsPathRooted(exe)||!string.Equals(Path.GetFileName(exe),"adb.exe",StringComparison.OrdinalIgnoreCase)||
               !File.Exists(exe)||!Backup.LocalDirectory(Path.GetDirectoryName(exe))||
               (File.GetAttributes(exe)&FileAttributes.ReparsePoint)!=0)
                throw new Stop("Select adb.exe from a local Windows Platform-Tools folder without links.");
            adb=exe;
            wired=Text("-d get-serialno",token,15).Trim();
            transport=Select(wired,Text("devices -l",token,15));
            roots=ParseRoots(EncodedText(Probe.Replace("\n"," ").Replace("\r"," "),token,25));
            if(roots.Count==1)Root=roots.Keys.Single();
        }
        string Identify(CancellationToken token) {
            if(Text("-d get-serialno",token,15).Trim()!=wired)throw new Stop("The handheld changed. Scan again.");
            return Select(wired,Text("devices -l",token,15));
        }
        public static string Select(string wired,string output){
            if(!Regex.IsMatch(wired,@"\A[a-zA-Z0-9._-]{1,128}\z")||wired=="unknown")throw new Stop(Problem);
            string[] lines=output.Split(new[]{'\n','\r'},StringSplitOptions.RemoveEmptyEntries)
                .Where(s=>s.Trim().Length!=0&&!s.StartsWith("List of devices attached",StringComparison.Ordinal)).ToArray();
            if(lines.Length!=1)throw new Stop(Problem);
            var fields=Regex.Split(lines[0].Trim(),@"\s+");
            if(fields.Length<3||fields[0]!=wired||fields[1]!="device")throw new Stop(Problem);
            var ids=fields.Where(f=>f.StartsWith("transport_id:",StringComparison.Ordinal)).ToArray();
            if(ids.Length!=1 || !Regex.IsMatch(ids[0],@"\Atransport_id:[1-9][0-9]{0,18}\z"))throw new Stop(Problem);
            return ids[0].Substring(13);
        }
        static void ValidateRoot(string root) {
            if(root!="/userdata" && !Regex.IsMatch(root,@"\A/(?:media|mnt)/[\p{L}\p{N}_-][\p{L}\p{N}._ -]{0,126}\z"))
                throw new Stop("Unsupported save location. Check the card layout.");
        }
        internal static Dictionary<string,string> ParseRoots(string data) {
            var fields=data.Split('\0');
            if(fields.Length<3 || fields.Length%2!=1 || fields[0]!="ROOTS" ||
               fields[fields.Length-2]!="DONE" || fields.Last()!="")
                throw new Stop("Could not verify KNULLI storage. Check firmware and USB mode.");
            var result=new Dictionary<string,string>(StringComparer.Ordinal);
            var seen=new HashSet<string>(StringComparer.Ordinal);
            for(int i=1;i<fields.Length-2;i+=2) {
                string path=fields[i], id=fields[i+1];
                ValidateRoot(path);
                if(!seen.Add(path)||!Regex.IsMatch(id,@"\A[0-9]+:[0-9]+\z"))throw new Stop(Problem);
                // A second mount of the same directory is not another set of saves.
                if(!result.ContainsValue(id))result.Add(path,id);
            }
            if(result.Count==0)throw new Stop("No supported save directory found. Check your SD card and USB mode.");
            return result;
        }
        public void ChooseRoot(string value) {
            if(value==null||!roots.ContainsKey(value))throw new Stop("Choose a detected save folder first.");
            Root=value;
        }
        static string Quote(string value) { return "'"+value.Replace("'","'\\''")+"'"; }
        static string Enter(string root,string id) {
            ValidateRoot(root);
            if(!Regex.IsMatch(id,@"\A[0-9]+:[0-9]+\z"))throw new Stop(Problem);
            var path=Quote(root);
            return "test ! -L "+Quote("/"+root.Split('/')[1])+" && test ! -L "+path+
                " && cd "+path+" && test -d saves && test ! -L saves && test $(stat -c '%d:%i' saves) = "+id;
        }
        // ADB shell joins its arguments. Pass exactly one Windows argument, with every
        // path component validated and the complete remote path quoted for POSIX sh.
        static string Shell(string command) { return "shell \""+command.Replace("\"","\\\"")+"\""; }
        internal static string Command(string root,string id,string file) {
            Backup.Validate(file);
            var command=Enter(root,id);
            for(int offset="saves/".Length;;) {
                int end=file.IndexOf('/',offset);
                command+=" && test ! -L "+Quote(end<0?file:file.Substring(0,end));
                if(end<0)break;
                offset=end+1;
            }
            if(command.Length>1800)throw new Stop("This save path is too deeply nested for USB transfer.");
            return Shell(command+" && test -f "+Quote(file)+" && base64 < "+Quote(file)+" && printf '!'");
        }
        string ScanFolder(string script,CancellationToken token){
            if(Root==null)throw new Stop("Choose a save folder first.");
            if(Identify(token)!=transport)throw new Stop("The USB connection changed. Scan again.");
            return EncodedText(Firmware+" && "+Enter(Root,roots[Root])+script,token,300);
        }
        public string[] Preview(CancellationToken token) {
            return Backup.Preview(ScanFolder(ListFiles+@" && printf 'DONE\000'",token));
        }
        public string Inventory(CancellationToken token){
            return ScanFolder(Scan,token);
        }
        public void Read(string name,Stream dest,CancellationToken token){
            Run("-t "+transport+" "+Command(Root,roots[Root],name),dest,token,300,512L*1024*1024,true);
        }
        string EncodedText(string script,CancellationToken token,int seconds) {
            // The inner BEGIN/END records detect remote failures even when the final pipe succeeds.
            return Text("-t "+transport+" "+Shell("( "+script+" ) | base64 && printf '!'"),token,seconds,true);
        }
        string Text(string args,CancellationToken token,int seconds,bool encoded=false){
            using(var stream=new MemoryStream()){
                Run(args,stream,token,seconds,16L*1024*1024,encoded);
                return Backup.UTF8.GetString(stream.ToArray());
            }
        }
        // Legacy adbd only provides a PTY and rewrites LF to CR CR LF. Decode in bounded
        // chunks, accepting only line breaks between Base64 data and a final success marker.
        internal static void Decode(Stream src,Stream dest,long limit,CancellationToken token) {
            var bytes=new byte[65536];
            var chars=new char[65536];
            int used=0, n;
            bool ended=false, padded=false;
            while((n=src.Read(bytes,0,bytes.Length))>0) {
                token.ThrowIfCancellationRequested();
                for(int i=0;i<n;i++) {
                    char c=(char)bytes[i];
                    if(ended)throw new Stop(Problem);
                    if(c=='\r'||c=='\n')continue;
                    if(c=='!'){ ended=true; continue; }
                    if(c=='=')padded=true;
                    else if(padded||c<=' ')throw new Stop(Problem);
                    chars[used++]=c;
                    if(used==chars.Length) {
                        WriteBlock(chars,used,dest,ref limit);
                        used=0;
                    }
                }
            }
            if(!ended)throw new Stop("USB transfer interrupted. Check the cable and scan again.");
            if(used!=0)WriteBlock(chars,used,dest,ref limit);
        }
        static void WriteBlock(char[] chars,int used,Stream dest,ref long limit) {
            byte[] block;
            try{block=Convert.FromBase64CharArray(chars,0,used);}
            catch(FormatException){throw new Stop("Invalid USB data. No backup was finalized.");}
            limit-=block.Length;
            if(limit<0)throw new Stop("A save or inventory exceeds the preview size limit.");
            dest.Write(block,0,block.Length);
        }
        void Run(string args,Stream dest,CancellationToken token,int seconds,long limit,bool encoded) {
            RunProcess(adb,args,dest,token,seconds,limit,encoded);
        }
        internal static void RunProcess(string executable,string args,Stream dest,CancellationToken token,int seconds,long limit,bool encoded) {
            token.ThrowIfCancellationRequested();
            var info=new ProcessStartInfo(executable,args){
                WorkingDirectory=Path.GetDirectoryName(executable),UseShellExecute=false,CreateNoWindow=true,
                RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true
            };
            foreach(string key in new[]{"ADB_SERVER_SOCKET","ANDROID_ADB_SERVER_ADDRESS","ANDROID_ADB_SERVER_PORT","ANDROID_SERIAL","ADB_TRACE","ADB_VENDOR_KEYS","ADB_MDNS_AUTO_CONNECT"})
                info.EnvironmentVariables.Remove(key);
            info.EnvironmentVariables["ADB_MDNS_AUTO_CONNECT"]="0";
            using(var proc=new Process{StartInfo=info})
            using(var timeout=CancellationTokenSource.CreateLinkedTokenSource(token)){
                timeout.CancelAfter(TimeSpan.FromSeconds(seconds));
                if(!proc.Start()) throw new Stop(Problem);
                using(timeout.Token.Register(()=>{try{if(!proc.HasExited)proc.Kill();}catch(InvalidOperationException){}catch(System.ComponentModel.Win32Exception){}})){
                    try {
                        proc.StandardInput.Close();
                        proc.ErrorDataReceived+=(s,e)=>{};
                        proc.BeginErrorReadLine();
                        var src=proc.StandardOutput.BaseStream;
                        if(encoded)Decode(src,dest,limit,timeout.Token);
                        else {
                            int n;var buffer=new byte[4096];
                            while((n=src.Read(buffer,0,buffer.Length))>0){
                                timeout.Token.ThrowIfCancellationRequested();
                                limit-=n;
                                if(limit<0)throw new Stop(Problem);
                                dest.Write(buffer,0,n);
                            }
                        }
                        proc.WaitForExit();
                        timeout.Token.ThrowIfCancellationRequested();
                        if(proc.ExitCode!=0)throw new Stop(Problem);
                    }catch{
                        bool timedOut=timeout.IsCancellationRequested;
                        timeout.Cancel();
                        token.ThrowIfCancellationRequested();
                        if(timedOut)throw new Stop("The handheld timed out. Check the cable and keep existing backups.");
                        throw;
                    }
                }
            }
        }
    }
}
