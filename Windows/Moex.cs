using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace TradingAgent {
// Private CA only for this ISS request. Neither the system trust store nor the
// identity of the HTTPS peer changes when using an OpenSSH local forward.
internal static class Moex {
    static Process Start(string tool, string args, bool capture) {
        var info = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,tool),args) {
            CreateNoWindow=true, UseShellExecute=false, RedirectStandardOutput=capture,
            RedirectStandardError=true, RedirectStandardInput=true
        };
        if(capture) info.StandardOutputEncoding=Encoding.UTF8;
        try {
            var child=Process.Start(info);
            child.StandardInput.Close();
            child.BeginErrorReadLine();
            return child;
        } catch (Win32Exception) {
            throw new InvalidDataException(capture ? "Для доступа к Мосбирже требуется системный curl.exe." :
                "Включите компонент Windows «Клиент OpenSSH» или отключите SSH в настройках.");
        }
    }
    static void Stop(Process child) {
        try { if(child!=null && !child.HasExited) child.Kill(); }
        catch(InvalidOperationException) {} catch(Win32Exception) {}
    }
    static int Port() {
        var listener=new TcpListener(IPAddress.Loopback,0);
        try { listener.Start(); return ((IPEndPoint)listener.LocalEndpoint).Port; }
        finally { listener.Stop(); }
    }
    static async Task AwaitForward(Process child,int port,CancellationToken token) {
        for(int i=0;i<120 && !child.HasExited;i++) {
            token.ThrowIfCancellationRequested();
            using(var tcp=new TcpClient()) {
                if(await Task.Run(()=> {
                    try { tcp.Connect(IPAddress.Loopback,port); return true; }
                    catch(SocketException){ return false; }
                },token)) return;
            }
            await Task.Delay(100,token);
        }
        throw new InvalidDataException("Не удалось открыть туннель. Проверьте имя хоста, известный ключ сервера и вход без пароля в OpenSSH.");
    }
    internal static string CheckedRoot() {
        string cert=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"MoexRoot.crt");
        using(var sha=SHA256.Create()) {
            string fingerprint=BitConverter.ToString(sha.ComputeHash(File.ReadAllBytes(cert))).Replace("-","");
            Json.Check(fingerprint=="936A43FEA6E8E525BCC0F81ACD9C3D21B4FC4B9B68ACEA7906D698005AFC6504","Переустановите сертификат вместе с приложением.");
        }
        return cert;
    }
    public static async Task<object> Fetch(Uri uri,string alias,CancellationToken token) {
        Json.Check(uri.Scheme=="https" && uri.Host=="iss.moex.com" && uri.IsDefaultPort &&
            uri.UserInfo=="" && uri.AbsolutePath.StartsWith("/iss/",StringComparison.Ordinal) &&
            !Regex.IsMatch(uri.AbsoluteUri,@"[""\\\p{Cc}]") &&
            (alias=="" || Regex.IsMatch(alias,@"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}\z")),"Неверный адрес ISS.");
        string cert=CheckedRoot();
        string args="-q --silent --globoff --proto =https --noproxy \"*\" --tlsv1.2 --cacert \""+cert+
            "\" --max-filesize 8388608 --connect-timeout 5 --max-time 10 --compressed --header \"Accept: application/json\" --user-agent TradingAgentWindows/0.4.5 --write-out \"%{http_code}\"";
        Process ssh=null;
        CancellationTokenRegistration onCancel=default;
        try {
            token.ThrowIfCancellationRequested();
            if(alias!="") {
                int port=Port();
                ssh=Start(@"OpenSSH\ssh.exe","-N -T -a -x -o ControlMaster=no -o ControlPersist=no -o BatchMode=yes -o StrictHostKeyChecking=yes "+
                    "-o UpdateHostKeys=no -o PermitLocalCommand=no -o ExitOnForwardFailure=yes -o ConnectTimeout=10 "+
                    "-L 127.0.0.1:"+port+":iss.moex.com:443 "+alias,false);
                onCancel=token.Register(()=>Stop(ssh));
                await AwaitForward(ssh,port,token);
                args+=" --connect-to iss.moex.com:443:127.0.0.1:"+port;
            }
            token.ThrowIfCancellationRequested();
            using(var curl=Start("curl.exe",args+" --url \""+uri.AbsoluteUri+"\"",true))
            using(token.Register(()=>Stop(curl))) {
                string data=await curl.StandardOutput.ReadToEndAsync();
                await Task.Run(()=>curl.WaitForExit());
                token.ThrowIfCancellationRequested();
                // Only DNS, TCP, timeout, partial connection and TLS failures allow a public fallback.
                if (Array.IndexOf(new[]{5,6,7,18,28,35,52,55,56,60},curl.ExitCode)>=0)
                    return new {status=0,body=""};
                Json.Check(curl.ExitCode==0 && data.Length>=3 && data.Length<=8388611,
                    "Не удалось прочитать ответ Мосбиржи.");
                int status=int.Parse(data.Substring(data.Length-3),CultureInfo.InvariantCulture);
                return new {status,body=data.Substring(0,data.Length-3)};
            }
        } finally { onCancel.Dispose(); Stop(ssh); if(ssh!=null)ssh.Dispose(); }
    }
}
}
