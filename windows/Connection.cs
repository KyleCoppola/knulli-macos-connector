using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Text.RegularExpressions;
using System.Threading;

namespace KnulliPreview {
    sealed partial class Usb {
        public string DeviceId {get{return Connection.Id(wired);}}
        public void Check(CancellationToken token) {
            if(Identify(token)!=transport)throw new Stop("USB target changed. Reconnect first.");
        }
        public void Execute(string command,Stream output,CancellationToken token,long limit) {
            Run("-t "+transport+" "+Shell(command),output,token,1800,limit,true);
        }
        public void Push(string source,string temporary,CancellationToken token){
            Check(token);
            Run("-t "+transport+" push \""+source+"\" \""+temporary+"\"",Stream.Null,token,1800,16777216,false);
        }
        public ProcessStartInfo Terminal(){Check(CancellationToken.None);return new ProcessStartInfo(adb,"-t "+transport+" shell");}
    }

    sealed class Connection {
        public readonly Usb Cable;
        readonly string host,identity,pins;
        public readonly string IdCode;
        public string Kind {get{return Cable!=null?"USB":"Wi-Fi";}}
        static string Exe(string name){
            var dir=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),"OpenSSH");
            var path=Path.Combine(dir,name+".exe");
            if(!File.Exists(path))throw new Stop("Install Windows OpenSSH Client to use Wi-Fi.");
            return path;
        }
        public static string Id(string key){
            return Backup.Hash(new MemoryStream(Backup.UTF8.GetBytes(key)),CancellationToken.None).Substring(0,20);
        }
        public Connection(Usb usb){Cable=usb;IdCode=usb.DeviceId;}
        public static string OnlyPair(string home){
            if(!Backup.LocalDirectory(home))return "";
            var profiles=Directory.GetDirectories(home,"pair-*").Where(p=>
                Regex.IsMatch(Path.GetFileName(p),@"\Apair-[a-f0-9]{32}\z")&&Backup.LocalDirectory(p)&&
                File.Exists(Path.Combine(p,"verified"))).Take(2).ToArray();
            return profiles.Length==1?profiles[0]:"";
        }
        public Connection(string profile){
            string home=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"KnulliConnector");
            if(!Backup.LocalDirectory(profile)||!string.Equals(Path.GetDirectoryName(profile),home,StringComparison.OrdinalIgnoreCase)||
                !Regex.IsMatch(Path.GetFileName(profile),@"\Apair-[a-f0-9]{32}\z"))throw new Stop("Pair this PC over USB first.");
            identity=Path.Combine(profile,"id_ed25519");pins=Path.Combine(profile,"paired_host");
            foreach(string f in new[]{identity,pins,Path.Combine(profile,"address"),Path.Combine(profile,"device")}){
                if(!File.Exists(f)||(File.GetAttributes(f)&FileAttributes.ReparsePoint)!=0)throw new Stop("Check the saved pairing or pair again over USB.");
            }
            host=Address(File.ReadAllText(Path.Combine(profile,"address")));
            IdCode=File.ReadAllText(Path.Combine(profile,"device"));
            if(!Regex.IsMatch(IdCode,@"\A[a-f0-9]{20}\z"))throw new Stop("Invalid pairing record.");
        }
        static string Arg(string value){return "\""+value.Replace("\"","\\\"")+"\"";}
        string Options {
            get {
                string known=pins.Replace('\\','/').Replace("%","%%");
                return "-F none -i "+Arg(identity)+" -o BatchMode=yes -o StrictHostKeyChecking=yes -o IdentitiesOnly=yes "+
                    "-o IdentityAgent=none -o HostKeyAlias=knulli-usb-paired -o HostKeyAlgorithms=ssh-ed25519 "+
                    "-o UpdateHostKeys=no -o GlobalKnownHostsFile=NUL -o ConnectTimeout=8 -o "+
                    Arg("UserKnownHostsFile=\""+known+"\"")+" ";
            }
        }
        public void Terminal(){
            var start=Cable!=null?Cable.Terminal():new ProcessStartInfo(Exe("ssh"),Options+"-t root@"+host);
            start.UseShellExecute=true;start.WorkingDirectory=Path.GetDirectoryName(start.FileName);
            Process.Start(start);
        }
        void Output(string command,Stream data,long limit,CancellationToken token){
            if(Cable!=null)Cable.Execute(command,data,token,limit);
            else {
                string ssh=Exe("ssh");
                try{Usb.RunProcess(ssh,Options+"-T root@"+host+" "+Arg(command),data,token,1800,limit,true);}
                catch(Stop){throw new Stop("Wi-Fi read or command failed. Check SSH, address and paired host identity. Verify the destination before retrying.");}
            }
        }
        public void Fetch(string guards,string quotedPath,Stream dest,CancellationToken token){
            Output(guards+" && test -f "+quotedPath+" && base64 < "+quotedPath+" && printf '!'",dest,long.MaxValue,token);
        }
        public void Send(string source,string temporary,CancellationToken token){
            if(Cable!=null)Cable.Push(source,temporary,token);
            else Usb.RunProcess(Exe("scp"),Options+"-q "+Arg(source)+" "+Arg("root@"+host+":"+temporary),
                                 Stream.Null,token,1800,16777216,false);
        }
        public string Read(string script,CancellationToken token){
            // The success record is inside the pipe so it is absent if the left side fails.
            using(var memory=new MemoryStream()){
                Output("( ( "+script+" ) && printf '\\000OK\\000' ) | base64 && printf '!'",memory,32*1024*1024,token);
                string result=Backup.UTF8.GetString(memory.ToArray());
                if(!result.EndsWith("\0OK\0",StringComparison.Ordinal))throw new Stop("The device could not complete this operation. Check storage, links and permissions.");
                return result.Substring(0,result.Length-4);
            }
        }
        internal static string Address(string ip) {
            IPAddress parsed;
            if(!IPAddress.TryParse(ip,out parsed)||parsed.ToString()!=ip||parsed.AddressFamily!=System.Net.Sockets.AddressFamily.InterNetwork||
               IPAddress.IsLoopback(parsed)||parsed.GetAddressBytes()[0]==0||parsed.GetAddressBytes()[0]>=224)
                throw new Stop("Enter the current IPv4 address shown by your handheld.");
            return ip;
        }
        static string PublicKey(string data){
            var fields=data.Split(new[]{'\n','\r'},StringSplitOptions.RemoveEmptyEntries)
                .Where(s=>s.StartsWith("ssh-ed25519 ",StringComparison.Ordinal)).ToArray();
            if(fields.Length!=1)throw new Stop("A unique public Ed25519 key is required.");
            var bytes=Convert.FromBase64String(fields[0].Split(' ')[1]);
            byte[] prefix=Backup.UTF8.GetBytes("\0\0\0\u000bssh-ed25519\0\0\0 ");
            if(bytes.Length!=51||!bytes.Take(prefix.Length).SequenceEqual(prefix))throw new Stop("Unexpected public key.");
            return "ssh-ed25519 "+Convert.ToBase64String(bytes);
        }
        public string Pair(string ip,string home,CancellationToken token,string existing=""){
            if(Cable==null)throw new Stop("Connect by USB before pairing.");
            Cable.Check(token);ip=Address(ip);
            var addresses=Read("ip -4 -o addr show | awk '{print $4}' | cut -d/ -f1",token);
            if(!addresses.Split('\n').Contains(ip))throw new Stop("This address is not assigned to the USB handheld.");
            var hostKey=PublicKey(Read("for f in /userdata/system/ssh/dropbear_ed25519_host_key /etc/dropbear/dropbear_ed25519_host_key; do "+
                "if test -s \"$f\"; then dropbearkey -y -f \"$f\" 2>/dev/null && exit 0; fi; done; cat /etc/ssh/ssh_host_ed25519_key.pub",token));
            if(!Backup.LocalDirectory(home))throw new Stop("No secure local settings folder.");
            string pin="knulli-usb-paired "+hostKey+"\n";
            if(string.IsNullOrEmpty(existing))existing=OnlyPair(home);
            bool reuse=false;
            if(!string.IsNullOrEmpty(existing)&&Directory.Exists(existing)){
                var saved=new Connection(existing);
                if(saved.IdCode==IdCode){
                    if(File.ReadAllText(saved.pins)!=pin)throw new Stop("The handheld host key changed. Verify the device and the saved pairing before continuing.");
                    reuse=true;
                }
            }
            string folder=reuse?existing:Directory.CreateDirectory(Path.Combine(home,"pair-"+Guid.NewGuid().ToString("N"))).FullName;
            string key=Path.Combine(folder,"id_ed25519");
            string generator=Exe("ssh-keygen");
            if(!reuse){
                Usb.RunProcess(generator,"-q -t ed25519 -N \"\" -C knulli-connector-windows -f "+Arg(key),Stream.Null,token,20,65536,false);
                File.WriteAllText(Path.Combine(folder,"paired_host"),pin);
                File.WriteAllText(Path.Combine(folder,"address"),ip);
                File.WriteAllText(Path.Combine(folder,"device"),IdCode);
            }
            string pub;
            using(var output=new MemoryStream()){
                Usb.RunProcess(generator,"-y -f "+Arg(key),output,token,20,65536,false);
                pub=PublicKey(Backup.UTF8.GetString(output.ToArray()));
            }
            if(pub!=PublicKey(File.ReadAllText(key+".pub")))throw new Stop("The Windows key files do not match.");
            Cable.Check(token);
            Read("umask 077; home=$(awk -F: '$1==\"root\" {print $6}' /etc/passwd); "+
                "case \"$home\" in /root|/userdata/system) ;; *) exit 1;; esac; dir=\"$home/.ssh\"; keys=\"$dir/authorized_keys\"; "+
                "test ! -L \"$dir\" && test ! -L \"$keys\" && mkdir -p \"$dir\" && "+
                "if test -e \"$keys\"; then test -f \"$keys\" && test -r \"$keys\" && test \"$(stat -c %h \"$keys\")\" = 1 || exit 1; fi && "+
                "(grep -qF '"+pub+"' \"$keys\" 2>/dev/null || printf '\\n%s\\n' '"+pub+" knulli-connector-windows' >> \"$keys\") && grep -qF '"+pub+"' \"$keys\"",token);
            if(reuse&&File.ReadAllText(Path.Combine(folder,"address"))!=ip){
                var temp=Path.Combine(folder,Guid.NewGuid().ToString("N"));
                File.WriteAllText(temp,ip);File.Replace(temp,Path.Combine(folder,"address"),null);
            }
            if(!File.Exists(Path.Combine(folder,"verified")))using(File.Create(Path.Combine(folder,"verified"))){}
            return folder;
        }
    }
}
