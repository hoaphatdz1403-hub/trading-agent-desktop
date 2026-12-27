using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace TradingAgent {
internal static class Network {
    internal static readonly Dictionary<string,string> Services = new Dictionary<string,string> {
        ["xai"]="https://api.grok.com/v1", ["openai"]="https://api.openai.com/v1",
        ["anthropic"]="https://api.anthropic.com/v1", ["gemini"]="https://generativelanguage.googleapis.com/v1beta",
        ["deepseek"]="https://api.deepseek.com", ["openrouter"]="https://openrouter.ai/api/v1",
        ["groq"]="https://api.groq.com/openai/v1", ["mistral"]="https://api.mistral.ai/v1",
        ["together"]="https://api.together.ai/v1", ["fireworks"]="https://api.fireworks.ai/inference/v1",
        ["openCodeGo"]="https://opencode.ai/inference/go", ["miniMaxPlan"]="https://api.minimax.io",
        ["nanoGPT"]="https://api.nano-gpt.com/api", ["synthetic"]="https://api.synthetic.new",
        ["ollamaCloud"]="https://ollama.com"
    };
    static readonly string[] publicSites={"iss.moex.com","www.tbank.ru","tradealmanac.com","query1.finance.yahoo.com","news.google.com","smart-lab.ru","api.stocktwits.com","www.reddit.com"};
    static readonly HttpClient http=CreateClient(true), loopback=CreateClient(false);
    static HttpClient CreateClient(bool proxy) => new HttpClient(new HttpClientHandler {
        UseProxy=proxy,
        AllowAutoRedirect=false, UseCookies=false, AutomaticDecompression=DecompressionMethods.Deflate|DecompressionMethods.GZip
    }) {Timeout=TimeSpan.FromMinutes(6),MaxResponseContentBufferSize=12*1024*1024};
    public static async Task<object> Send(Map p,Store store,CancellationToken token) {
        string target=p.Get("url"), provider=p.Get("provider"),method=p.Get("method"), body=p.Get("body");
        bool model=provider!="";
        Json.Check(Uri.TryCreate(target,UriKind.Absolute,out var uri) && uri.UserInfo=="" && uri.Fragment=="" &&
            !Regex.IsMatch(target,@"[\\\p{Cc}\s]"),"Проверьте адрес сервиса.");
        var headers=p.Child("headers");
        string accept=headers.Get("Accept"),key="";
        bool local=false, searchX=false;
        bool bankCard=!model && uri.Host=="www.tbank.ru";
        bool historyPage=!model && uri.Host=="tradealmanac.com";
        bool iss=!model && uri.Host=="iss.moex.com";
        if(!model) {
            if(bankCard || historyPage) {
                string pathPattern=bankCard ? @"^/invest/(stocks|bonds)/[A-Z0-9][A-Z0-9_.-]{0,23}/\z"
                    : @"^/ru/markets/ru/(stocks|bonds)/[a-z0-9][a-z0-9_.-]{0,23}/history\z";
                Json.Check(uri.Query=="" && Regex.IsMatch(uri.AbsolutePath,pathPattern) && accept=="text/html"
                    && !store.HasSecret(target),"Недопустимый запрос котировки.");
            }
            Json.Check(method=="GET" && uri.Scheme=="https" && uri.IsDefaultPort && publicSites.Contains(uri.Host)
                && (uri.Host!="www.reddit.com" || uri.AbsolutePath=="/search.json") &&
                (uri.Host!="iss.moex.com" || uri.AbsolutePath.StartsWith("/iss/",StringComparison.Ordinal)) &&
                body=="" && p.Get("key")=="" && p.Get("auth")=="" && p.Get("profileId")=="","Недопустимый запрос источника данных.");
        } else {
            string prefix=p.Get("baseURL").TrimEnd('/');
            bool custom=provider=="custom"||provider=="lmstudio"||provider=="ollama";
            Json.Check((custom || (Services.TryGetValue(provider,out string expected) && expected==prefix)) &&
                (method=="GET" || method=="POST") && target.StartsWith(prefix+"/",StringComparison.Ordinal)
                && !Regex.IsMatch(prefix,@"[%?#@]") && !Regex.IsMatch(target, @"/\.{1,2}(/|$)") &&
                !target.Contains("%") && uri.Query=="","Неверный маршрут запроса модели.");
            local=uri.Host=="127.0.0.1"||uri.Host=="localhost"||uri.Host=="[::1]";
            Json.Check((local && uri.Scheme=="http" || uri.Scheme=="https") &&
                (local || (provider!="ollama" && provider!="lmstudio")),"Для удалённого API нужен HTTPS.");
            key=p.Get("key").Trim();
            Json.Check(key=="" || (method=="GET" && Regex.IsMatch(key,@"^[!-~]{1,4096}\z")),"Проверьте ключ API.");
            if(provider=="xai" && method=="POST") {
                var data=Json.Parse(body);
                if(data.ContainsKey("tools")) {
                    var tools=data["tools"] as System.Collections.IList;
                    Json.Check(target==prefix+"/responses" && tools!=null && tools.Count==1 &&
                        (tools[0] as Map).Get("type")=="x_search" && store.CanSearchX(p,data.Get("model")),
                        "Отдельный поиск в X не разрешён для этой модели.");
                    searchX=true;
                }
            }
            if(key=="") key=store.Key(p);
            Json.Check(key!="" || local,"Введите ключ API для указанного подключения.");
            Json.Check(!store.HasSecret(body) && !store.HasSecret(target) && (key.Length<8 || !target.Contains(key)),"Ключ в тексте запроса. Вызов отменён.");
        }
        if(iss && store.Ssh!="") return await Moex.Fetch(uri,store.Ssh,token);
        using(var timed=CancellationTokenSource.CreateLinkedTokenSource(token))
        using(var message=new HttpRequestMessage(method=="POST"?HttpMethod.Post:HttpMethod.Get,uri)) {
            bool feed=uri.Host=="news.google.com"||uri.Host=="smart-lab.ru"||uri.Host=="api.stocktwits.com"||uri.Host=="www.reddit.com";
            int seconds=searchX?75:model && method=="POST"?300:feed?8:iss?7:historyPage?9:bankCard?10:25;
            timed.CancelAfter(TimeSpan.FromSeconds(bankCard ? seconds*2+1 : seconds+1));
            message.Headers.UserAgent.ParseAdd((uri.Host=="query1.finance.yahoo.com" ? "Mozilla/5.0 " : "")+"TradingAgentWindows/0.4.6");
            if(accept!="")message.Headers.Accept.ParseAdd(accept);
            if(method=="POST")message.Content=new StringContent(body,Encoding.UTF8,"application/json");
            if(model) {
                if(provider=="anthropic"){
                    message.Headers.Add("anthropic-version","2023-06-01");
                    message.Headers.Add("x-api-key",key);
                } else if(provider=="gemini") message.Headers.Add("x-goog-api-key",key);
                else if(key!="") message.Headers.Add("Authorization","Bearer "+key);
                if(provider=="openCodeGo" && Guid.TryParse(headers.Get("x-opencode-session"),out Guid session))
                    message.Headers.Add("x-opencode-session",session.ToString());
            }
            if(!local && (model || uri.Host!="iss.moex.com")) {
                var answer=await Internet.Send(message,body,seconds,timed.Token,bankCard);
                Json.Check(!store.HasSecret(answer.body) && (key.Length<8 || !answer.body.Contains(key)),"Сервис вернул ключ. Ответ отклонён.");
                return new {status=answer.status,body=answer.body};
            }
            try {
                using(var reply=await (local?loopback:http).SendAsync(message,timed.Token)) {
                    string data=await reply.Content.ReadAsStringAsync();
                    Json.Check(!store.HasSecret(data) && (key.Length<8 || !data.Contains(key)),"Сервис вернул ключ. Ответ отклонён.");
                    return new {status=(int)reply.StatusCode,body=data};
                }
            } catch(OperationCanceledException) when(iss && !token.IsCancellationRequested) {
                return new {status=0,body=""};
            } catch(HttpRequestException) {
                if(!model && uri.Host=="iss.moex.com")return await Moex.Fetch(uri,"",token);
                throw new InvalidDataException(local?"Нет связи с сервером модели. Запустите локальный сервер и проверьте порт.":"Нет безопасного соединения с "+uri.Host+". Проверьте подключение.");
            }
        }
    }
}
}
