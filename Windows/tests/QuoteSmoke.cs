// Integration test for the installed WinForms + WebView2 app, compiled separately.
// Quote scenarios simulate only outages. All successful HTTP replies are real.
// Screens uses offline demo data. It intercepts external links and forbids HTTP.
using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Reflection;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Web.Script.Serialization;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Map = System.Collections.Generic.Dictionary<string,object>;

class QuoteSmoke {
    static readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength=64*1024*1024 };
    static CoreWebView2 browser;
    static string scenario, root;
    static int code=1;
    static void Log(string value) {
        Console.WriteLine(value);
        File.AppendAllText("test-"+scenario+".log", value+Environment.NewLine,Encoding.UTF8);
    }
    static async Task<string> Eval(string expr) {
        return json.Deserialize<string>(await browser.ExecuteScriptAsync("(()=>{"+expr+"})()"));
    }
    static async Task Wait(string condition) {
        for(int i=0;i<600;i++) {
            string r=await Eval("if("+condition+")return 'ok'; const n=document.querySelector('#notice.warning'); return n && !n.hidden?n.innerText:'';");
            if(r=="ok")return;
            if(!String.IsNullOrEmpty(r))throw new Exception(r);
            await Task.Delay(150);
        }
        throw new TimeoutException(condition);
    }
    static async Task CheckOne(string market,string input,string id,string isin) {
        await Eval("document.querySelector('#new').click(); document.querySelector('[data-market="+market+"]').click();"+
            "const mode=document.querySelector('#mode');mode.value='quotes';mode.dispatchEvent(new Event('change'));"+
            "const field=document.querySelector('#ticker');field.value='"+input+"';field.dispatchEvent(new Event('input'));return 'ready';");
        await Wait("document.querySelector('#mode').value==='quotes' && !document.querySelector('#run').disabled && !document.querySelector('#date').value && !document.querySelector('#export-docx')");
        string previous=DateTime.UtcNow.AddHours(3).AddDays(-1).ToString("yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture);
        if(scenario=="history") await Eval("const d=document.querySelector('#date');d.value='"+previous+"';d.dispatchEvent(new Event('change'));return d.value;");
        await Eval("document.querySelector('#run').click();return 'running';");
        if(scenario=="history") {
            await Wait("document.querySelector('#notice.warning')?.innerText.includes('Нет подтверждённой истории') && !document.querySelector('aside').inert");
            await Eval("document.querySelector('#run').click();return 'retry';");
        }
        if(scenario=="offline") {
            await Wait("document.querySelector('#notice.warning')?.innerText.includes('Нет проверенной котировки') && !document.querySelector('aside').inert");
            if(Directory.GetFiles(Path.Combine(root,"Reports"),"*.json").Length!=0 ||
                await Eval("return document.querySelector('#export-docx')?'unexpected':'ok';")!="ok")
                throw new Exception("Unexpected report during outage");
            Log(id+" no false quote or report");
            return;
        }
        await Wait("document.querySelector('#export-docx') && !document.querySelector('aside').inert");
        string report=Directory.GetFiles(Path.Combine(root,"Reports"),"*.json").OrderByDescending(File.GetLastWriteTimeUtc).First();
        var run=json.Deserialize<Map>(File.ReadAllText(report));
        var asset=(Map)run[market=="bonds"?"bond":"stock"];
        string source=asset["priceSource"].ToString();
        string expected=scenario=="direct"?"MOEX ISS":(scenario=="reserve"||scenario=="history")?"TradeAlmanac":"Т-Инвестиции";
        if(scenario=="auto") expected=new[]{"MOEX ISS","TradeAlmanac","Т-Инвестиции"}.Single(x=>source.Contains(x));
        if(!source.Contains(expected)||asset["isin"].ToString()!=isin||
           asset[market=="bonds"?"secid":"symbol"].ToString()!=id||
           run["status"].ToString()!="completed"||((Map)run["request"])["mode"].ToString()!="quotes"||
           ((System.Collections.ICollection)run["callLog"]).Count!=0)throw new Exception("Wrong result: "+source);
        string view=await Eval("return document.querySelector('#view').innerText;");
        if(!view.Contains(expected))throw new Exception("Missing source in the UI: "+source);
        string stem=scenario+"-"+id;
        File.Copy(report,stem+".json",true);
        Log(stem+" "+source+" "+asset["priceDate"]+" "+asset["tradeTime"]+" "+asset[market=="bonds"?"pricePercent":"price"]);
        if(scenario=="history") {
            if(String.CompareOrdinal(asset["priceDate"].ToString(),previous)>0 || asset["tradeTime"]!=null ||
                asset.ContainsKey("accruedInterest") && asset["accruedInterest"]!=null ||
                asset.ContainsKey("couponPercent") && asset["couponPercent"]!=null)
                throw new Exception("Current data in historical report");
            return;
        }
        foreach(string ext in new[]{"docx","xlsx"}) {
            await Eval("document.querySelector('#export-"+ext+"').click();return 'saving';");
            await Wait("!document.querySelector('aside').inert && document.querySelector('#notice.success .small')?.textContent.endsWith('."+ext+"')");
            string path=await Eval("return document.querySelector('#notice.success .small').textContent;");
            if(!File.Exists(path) || new FileInfo(path).Length<1000)throw new Exception("Missing export");
            File.Copy(path,stem+"."+ext,true);
            Log(stem+"."+ext+" "+new FileInfo(path).Length);
        }
    }
    static int httpAttempts;
    static readonly System.Collections.Generic.List<string> links=new System.Collections.Generic.List<string>();
    static async Task Shot(string name) {
        await Task.Delay(550);
        string ok=await Eval("return (document.body.scrollWidth<=innerWidth+1 && !document.body.innerText.includes('C:\\\\Users') && !document.querySelector('input[type=password]')?.value)?'ok':'check';");
        if(ok!="ok")throw new Exception("Unexpected display or user data");
        using(var file=new FileStream(name+".png",FileMode.CreateNew,FileAccess.Write))
            await browser.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png,file);
        using(var img=System.Drawing.Image.FromFile(name+".png")){
            Log(name+" "+img.Width+"x"+img.Height);
            if(img.Width<1366||img.Height<768) throw new Exception("Screenshot too small");
        }
    }
    static async Task Demo(string n) {
        await Eval("document.querySelector('#new').click();const mode=document.querySelector('#mode');mode.value='demo';mode.dispatchEvent(new Event('change'));document.querySelectorAll('.examples button')["+n+"].click();return 'ok';");
        await Wait("document.querySelector('#export-docx') && !document.querySelector('aside').inert && document.querySelector('#view').innerText.includes('Учебный отчёт')");
    }
    static async Task Screens(WebView2 web) {
        web.Dock=DockStyle.None;
        web.Size=new System.Drawing.Size(1600,900);
        await Task.Delay(500);
        await Wait("document.querySelector('#mode').value==='quotes' && document.querySelectorAll('.examples button').length===3");
        await Shot("01-start");
        await Eval("document.querySelector('#report-ai').click();return 'ok';");
        await Wait("document.querySelector('#confirm').open && document.querySelector('#confirm-message').textContent.includes('публичная форма')");
        await Eval("document.querySelector('#decline').click();return 'ok';");
        await Wait("!document.querySelector('#confirm').open");
        await Task.Delay(300);
        if(links.Count!=0) throw new Exception("Unexpected link after decline");
        await Eval("document.querySelector('#privacy').click(); return 'ok';");
        await Task.Delay(300);
        await Eval("document.querySelector('#report-ai').click();return 'ok';");
        await Wait("document.querySelector('#confirm').open");
        await Eval("document.querySelector('#accept').click();return 'ok';");
        await Wait("!document.querySelector('#confirm').open");
        await Task.Delay(500);
        const string project="https://github.com/hoaphatdz1403-hub/trading-agent-desktop";
        if(!links.SequenceEqual(new[]{project+"/blob/main/PRIVACY.md",project+"/issues/new?template=ai-output.yml"}))
            throw new Exception("Unexpected link(s)");
        Log("Verified privacy and AI feedback URLs. Cancel sends nothing.");
        await Demo("0");
        await Shot("02-ofz");
        await Eval("Array.from(document.querySelectorAll('#view .tabs button')).find(b=>b.textContent.startsWith('Агенты')).click();return 'ok';");
        await Shot("03-agents");
        await Demo("1");
        await Shot("04-shares");
        await Eval("const btn=Array.from(document.querySelectorAll('#view button')).find(b=>b.textContent==='6 месяцев');btn.click();"+
            "const page=document.querySelector('#view .page');page.scrollTop=page.scrollHeight;return 'ok';");
        await Wait("document.querySelector('#view svg.plot polyline')");
        await Shot("07-chart");
        await Eval("document.querySelector('#settings').click();return 'ok';");
        await Wait("document.querySelector('#preferences').open");
        await Shot("05-analysis");
        await Eval("Array.from(document.querySelectorAll('#settings-tabs button')).find(b=>b.textContent==='Модели по ролям').click();return 'ok';");
        await Shot("06-models");
        await Eval("document.querySelector('#close').click();return 'ok';");
        await Wait("!document.querySelector('#preferences').open");
        if(Directory.GetFiles(Path.Combine(root,"Reports"),"*.json").Length!=2)throw new Exception("Demo saves missing");

        // A deliberately invalid test value is kept in the isolated profile only.
        await Eval("document.querySelector('#new').click();document.querySelector('#models').click();return 'ok';");
        await Wait("document.querySelector('#preferences').open && document.querySelector('#api-key') && document.querySelector('#budget')");
        await Eval("const k=document.querySelector('#api-key');k.value='TEST-INVALID-NETWORK-DISABLED';k.dispatchEvent(new Event('input'));"+
            "const b=document.querySelector('#budget');b.value='0.5';b.dispatchEvent(new Event('change'));"+
            "document.querySelector('#save').click();return 'ok';");
        await Wait("!document.querySelector('#preferences').open && document.querySelector('#mode').value==='live'");
        await Eval("document.querySelectorAll('.examples button')[1].click();document.querySelector('#run').click();return 'ok';");
        await Wait("document.querySelector('#confirm').open && document.querySelector('#confirm-message').textContent.includes('api.grok.com')");
        await Eval("document.querySelector('#decline').click();return 'ok';");
        await Wait("!document.querySelector('#confirm').open && !document.querySelector('aside').inert");
        await Task.Delay(300);
        if(httpAttempts!=0 || Directory.GetFiles(Path.Combine(root,"Reports"),"*.json").Length!=2)
            throw new Exception("Unexpected request or report after cancelling cloud consent");
        Log("No HTTP in demo or after cloud cancellation. No real credentials used.");
    }
    static async Task Run(Form window) {
        var web=(WebView2)window.Controls[0];
        for(int i=0;web.CoreWebView2==null && i<150;i++) await Task.Delay(200);
        browser=web.CoreWebView2;
        await Wait("document.querySelector('#inputs') && !document.querySelector('#inputs').inert");
        // Replace just the test instance's event dispatch for unreachable origins.
        // Neither the app, Windows networking, nor the WebView page is modified.
        var method=window.GetType().GetMethod("Receive",BindingFlags.Instance|BindingFlags.NonPublic);
        var handler=(EventHandler<CoreWebView2WebMessageReceivedEventArgs>)Delegate.CreateDelegate(
            typeof(EventHandler<CoreWebView2WebMessageReceivedEventArgs>),window,method);
        browser.WebMessageReceived-=handler;
        var interrupted=new System.Collections.Generic.HashSet<string>();
        browser.WebMessageReceived+=(sender,e)=>{
            var message=json.Deserialize<Map>(e.WebMessageAsJson);
            if(scenario=="screens" && (string)message["action"]=="open") {
                var request=(Map)message["payload"];
                links.Add(request.Count==1?(string)request["url"]:"Unexpected link payload");
                browser.PostWebMessageAsJson(json.Serialize(new {id=message["id"],value=true}));
                return;
            }
            if((string)message["action"]=="http") {
                if(scenario=="screens") {
                    httpAttempts++;
                    browser.PostWebMessageAsJson(json.Serialize(new {id=message["id"],error="HTTP disabled in this test"}));
                    return;
                }
                var request=(Map)message["payload"];
                string domain=new Uri((string)request["url"]).Host;
                if((string)request["method"]!="GET" || !new[]{"iss.moex.com","tradealmanac.com","www.tbank.ru","smart-lab.ru"}.Contains(domain))
                    throw new Exception("Unexpected request");
                if(scenario=="history" && domain=="tradealmanac.com" && interrupted.Add((string)request["url"])) {
                    Log("simulate temporary service page");
                    browser.PostWebMessageAsJson(json.Serialize(new {id=message["id"],value=new {status=200,body="<html>Unavailable</html>"}}));
                    return;
                }
                bool skip=scenario=="offline" || (scenario!="direct" && scenario!="auto" && domain=="iss.moex.com") ||
                    (scenario=="broker" && domain=="tradealmanac.com");
                Log((skip?"simulate outage ":"GET ")+domain);
                if(skip) {
                    browser.PostWebMessageAsJson(json.Serialize(new {id=message["id"],value=new {status=domain=="iss.moex.com"?0:503,body=""}}));
                    return;
                }
            }
            handler(sender,e);
        };
        if(scenario=="screens") { await Screens(web); return; }
        await CheckOne("bonds","26238","SU26238RMFS4","RU000A1038V6");
        await CheckOne("moex","SBER","SBER","RU0009029540");
    }
    [STAThread] static int Main(string[] args) {
        scenario=args[0];
        if(!new[]{"screens","auto","direct","reserve","broker","history","offline"}.Contains(scenario))return 2;
        root=Path.Combine(Path.GetTempPath(),"TradingAgentTest-"+Guid.NewGuid().ToString("N"));
        var assembly=Assembly.LoadFrom(args[1]);
        var field=assembly.GetType("TradingAgent.Store").GetField("Root",BindingFlags.Static|BindingFlags.NonPublic);
        // .NET Framework 4.8. Create a new store before constructing the window.
        field.SetValue(null,root);
        if((string)field.GetValue(null)!=root)throw new Exception("Isolated store unavailable");
        Application.EnableVisualStyles();
        using(var form=(Form)Activator.CreateInstance(assembly.GetType("TradingAgent.Client"),true)) {
            form.Shown+=async delegate {
                try { await Run(form); code=0; Log("PASS "+scenario); }
                catch(Exception e){Log("FAIL "+e.ToString());}
                finally {form.Close();}
            };
            Application.Run(form);
        }
        return code;
    }
}
