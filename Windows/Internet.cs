using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace TradingAgent {
// Windows 11 ships curl with dual-stack connection racing. A broken IPv6
// route must not stall the whole request or cause a second billable POST.
internal static class Internet {
    const int MaxBytes = 12*1024*1024;
    static void Option(StringBuilder buffer,string name,string value) {
        if(value.IndexOfAny(new[]{'\0','\r','\n'})>=0)
            throw new InvalidDataException("Недопустимое значение параметра запроса.");
        buffer.Append(name).Append(" = \"").Append(value.Replace("\\","\\\\").Replace("\"","\\\"")).Append("\"\n");
    }
    public static async Task<(int status,string body)> Send(HttpRequestMessage message,string body,int seconds,CancellationToken token,bool bankCard=false,bool extraRoot=false) {
        var uri=message.RequestUri;
        Json.Check(uri.Scheme=="https" && uri.UserInfo=="" && uri.Fragment=="","Для удалённого API нужен HTTPS.");
        // Neither the API key nor the prompt appears in arguments, environment or files.
        var options=new StringBuilder();
        Option(options,"url",uri.AbsoluteUri);
        if(bankCard) {
            Json.Check(message.Method==HttpMethod.Get && uri.Host=="www.tbank.ru" && uri.IsDefaultPort &&
                uri.Query=="" && body=="" && !message.Headers.Contains("Authorization"),"Недопустимый запрос карточки.");
            if(extraRoot) Option(options,"cacert",Moex.CheckedRoot());
        }
        foreach(var header in message.Headers)
            Option(options,"header",header.Key+": "+string.Join(header.Key=="User-Agent"?" ":", ",header.Value));
        if(message.Method==HttpMethod.Post) {
            Json.Check(body.StartsWith("{",StringComparison.Ordinal) && body.Length<4*1024*1024,
                "Слишком большой или некорректный JSON-запрос.");
            Option(options,"header","Content-Type: application/json; charset=utf-8");
            Option(options,"data-binary",body);
        }
        byte[] bytes=Encoding.UTF8.GetBytes(options.ToString());
        var info=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"curl.exe"),
            "-q --silent --globoff --proto =https --tlsv1.2 --compressed --connect-timeout 10 --max-time "+
            seconds+" --max-filesize "+MaxBytes+" --write-out \"%{http_code}\" --config -") {
            CreateNoWindow=true,UseShellExecute=false,RedirectStandardInput=true,
            RedirectStandardOutput=true,RedirectStandardError=true
        };
        token.ThrowIfCancellationRequested();
        using(var proc=new Process{StartInfo=info}){
            try { proc.Start(); }
            catch(Win32Exception) { throw new InvalidDataException("Не удалось запустить системный curl.exe для доступа к сети."); }
            Action stop=()=>{
                try { if(!proc.HasExited)proc.Kill(); }
                catch(InvalidOperationException){} catch(Win32Exception){}
            };
            using(token.Register(stop)){
                try {
                    proc.BeginErrorReadLine();
                    using(var input=proc.StandardInput.BaseStream) {
                        await input.WriteAsync(bytes,0,bytes.Length,token).ConfigureAwait(false);
                    }
                    using(var output=new MemoryStream()) {
                        var buf=new byte[32768];
                        var stream=proc.StandardOutput.BaseStream;
                        int n;
                        while((n=await stream.ReadAsync(buf,0,buf.Length,token).ConfigureAwait(false))>0) {
                            Json.Check(output.Length+n<=MaxBytes+3,"Ответ сервера слишком большой.");
                            output.Write(buf,0,n);
                        }
                        await Task.Run(()=>proc.WaitForExit()).ConfigureAwait(false);
                        token.ThrowIfCancellationRequested();
                        // A Russian Trusted Root chain is common on the broker's public cards.
                        // Retry only this anonymous GET on certificate failure. Never retry a model call.
                        if(proc.ExitCode==60 && bankCard && !extraRoot)
                            return await Send(message,body,seconds,token,true,true).ConfigureAwait(false);
                        Json.Check(proc.ExitCode==0 && output.Length>=3,"Ошибка соединения с "+uri.Host+" (curl "+proc.ExitCode+").");
                        int len=(int)output.Length-3;
                        int status=int.Parse(Encoding.ASCII.GetString(output.GetBuffer(),len,3),CultureInfo.InvariantCulture);
                        return (status,Encoding.UTF8.GetString(output.GetBuffer(),0,len).TrimStart('\uFEFF'));
                    }
                } catch(IOException){
                    token.ThrowIfCancellationRequested();
                    throw new InvalidDataException("Прервано соединение с "+uri.Host+".");
                } finally { Array.Clear(bytes,0,bytes.Length);stop(); }
            }
        }
    }
}
}
