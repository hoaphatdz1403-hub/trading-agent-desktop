using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Map = System.Collections.Generic.Dictionary<string,object>;

[assembly: System.Runtime.Versioning.TargetFramework(".NETFramework,Version=v4.8")]
[assembly: AssemblyTitle("Trading Agent")]
[assembly: AssemblyProduct("Trading Agent Desktop")]
[assembly: AssemblyCompany("Trading Agent Desktop contributors")]
[assembly: AssemblyCopyright("Copyright (c) 2026 Trading Agent Desktop contributors")]
[assembly: AssemblyInformationalVersion("0.4.6.0")]
[assembly: AssemblyVersion("0.4.6.0")]
[assembly: AssemblyFileVersion("0.4.6.0")]

namespace TradingAgent {
internal static class Json {
    public static string Get(this Map data, string field) =>
        data != null && data.TryGetValue(field, out var value) && value is string s ? s : "";
    public static bool Flag(this Map data, string field) =>
        data != null && data.TryGetValue(field, out var value) && value is bool b && b;
    public static Map Child(this Map data, string field) =>
        data != null && data.TryGetValue(field, out var value) ? value as Map : null;
    public static JavaScriptSerializer Codec() => new JavaScriptSerializer { MaxJsonLength = 64*1024*1024 };
    public static string Serialize(object o) => Codec().Serialize(o);
    public static Map Parse(string s) => Codec().DeserializeObject(s) as Map ?? throw new InvalidDataException("Неверный формат данных.");
    public static void Check(bool ok, string msg) { if (!ok) throw new InvalidDataException(msg); }
}

internal sealed class Client : Form {
    const string Origin = "https://trading-agent.invalid/";
    const string Page = Origin+"index.html";
    readonly WebView2 web = new WebView2 { Dock = DockStyle.Fill };
    readonly HashSet<string> saved = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    readonly Store store;
    CancellationTokenSource cancel = new CancellationTokenSource();

    [STAThread] static void Main() {
        System.Net.ServicePointManager.SecurityProtocol = System.Net.SecurityProtocolType.SystemDefault;
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        string instance;
        try { instance = Store.MutexName; }
        catch (TypeInitializationException) {
            MessageBox.Show("Не удалось открыть профиль пакета. Проверьте установку Trading Agent.", "Trading Agent");
            return;
        }
        using (var once = new Mutex(true, instance, out bool first)) {
            if (!first) {
                MessageBox.Show("Приложение уже открыто. Перейдите к нему на панели задач.", "Trading Agent");
                return;
            }
            try { Application.Run(new Client()); }
            catch (Exception e) { MessageBox.Show("Ошибка запуска. "+e.Message, "Trading Agent"); }
        }
    }
    Client() {
        store = new Store();
        Text = "Trading Agent";
        Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        StartPosition = FormStartPosition.CenterScreen;
        AutoScaleMode = AutoScaleMode.Dpi;
        var area=Screen.FromPoint(Cursor.Position).WorkingArea;
        float scale=DeviceDpi/96f;
        MinimumSize=new Size(Math.Min(area.Width,(int)(900*scale)),Math.Min(area.Height,(int)(610*scale)));
        ClientSize=new Size(Math.Min(area.Width-36,(int)(1280*scale)),Math.Min(area.Height-76,(int)(800*scale)));
        BackColor = Color.FromArgb(16,18,22);
        Controls.Add(web);
        Shown += Initialize;
        FormClosing += (s,e) => cancel.Cancel();
    }
    async void Initialize(object sender, EventArgs e) {
        try {
            var env = await CoreWebView2Environment.CreateAsync(null,Path.Combine(Store.Root,"WebView2"));
            if (IsDisposed) return;
            await web.EnsureCoreWebView2Async(env);
            var core = web.CoreWebView2;
            web.AllowExternalDrop = false;
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsGeneralAutofillEnabled = false;
            core.Settings.IsPasswordAutosaveEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.IsWebMessageEnabled = true;
            core.NewWindowRequested += (s,args) => args.Handled = true;
            core.PermissionRequested += (s,args) => args.State = CoreWebView2PermissionState.Deny;
            core.NavigationStarting += (s,args) => { if (args.Uri != Page) args.Cancel = true; };
            core.AddWebResourceRequestedFilter("*",CoreWebView2WebResourceContext.All);
            core.WebResourceRequested += (s,args) => {
                string path = args.Request.Uri;
                string name = path.StartsWith(Origin,StringComparison.Ordinal) ? path.Substring(Origin.Length) : "";
                Stream file = Regex.IsMatch(name,@"^[a-z]+\.(html|js|css)\z") ?
                    Assembly.GetExecutingAssembly().GetManifestResourceStream("ui."+name) : null;
                if (file == null) {
                    args.Response = env.CreateWebResourceResponse(null,404,"Not Found","Content-Type: text/plain");
                    return;
                }
                string mime = name.EndsWith(".js") ? "text/javascript" : name.EndsWith(".css") ? "text/css" : "text/html";
                args.Response = env.CreateWebResourceResponse(file,200,"OK","Content-Type: "+mime+"; charset=utf-8\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
            };
            core.WebMessageReceived += Receive;
            core.Navigate(Page);
        } catch (Exception error) {
            if (IsDisposed) return;
            if (error is WebView2RuntimeNotFoundException) {
                if (MessageBox.Show("Для запуска нужен Microsoft Edge WebView2 Runtime. Открыть официальный сайт Microsoft?",Text,
                    MessageBoxButtons.YesNo,MessageBoxIcon.Information)==DialogResult.Yes)
                    Open("https://developer.microsoft.com/microsoft-edge/webview2/");
            } else MessageBox.Show("Ошибка WebView2. "+error.Message,Text);
            Close();
        }
    }
    async void Receive(object sender, CoreWebView2WebMessageReceivedEventArgs e) {
        if (e.Source != Page) return;
        var response = new Map();
        try {
            var msg = Json.Parse(e.WebMessageAsJson);
            response["id"] = msg["id"];
            var payload = msg.Child("payload") ?? new Map();
            response["value"] = await DispatchRequest(msg.Get("action"),payload);
        } catch (OperationCanceledException) { response["error"] = "Запрос отменён или истекло время ожидания."; }
        catch (InvalidDataException ex) { response["error"] = ex.Message; }
        catch (IOException) { response["error"] = "Не удалось прочитать или записать файл. Проверьте доступ к папке и свободное место."; }
        catch (UnauthorizedAccessException) { response["error"] = "Нет доступа к папке. Попробуйте «Сохранить как…»."; }
        catch (Exception) { response["error"] = "Не удалось выполнить действие. Проверьте подключение и параметры приложения."; }
        if (!IsDisposed && !web.IsDisposed) {
            try { web.CoreWebView2.PostWebMessageAsJson(Json.Serialize(response)); }
            catch (InvalidOperationException) { }
        }
    }
    static void Open(string path) => Process.Start(new ProcessStartInfo(path){UseShellExecute=true});
    async Task<object> DispatchRequest(string action,Map p) {
        switch(action) {
            case "load": return store.Load();
            case "settings": return store.Settings(p);
            case "save": store.Save(p.Child("run")); return true;
            case "cancel":
                var old = cancel; cancel = new CancellationTokenSource(); old.Cancel(); old.Dispose(); return true;
            case "http": return await Network.Send(p,store,cancel.Token);
            case "open":
                Json.Check(Uri.TryCreate(p.Get("url"),UriKind.Absolute,out var link) && link.Scheme=="https" &&
                    link.UserInfo=="" && !link.IsLoopback,"Недопустимый адрес ссылки.");
                Open(link.AbsoluteUri); return true;
            case "export": return await Export(p);
            case "reveal":
            case "openFile":
                var path=p.Get("path");
                Json.Check(saved.Contains(path) && File.Exists(path),"Сохраните отчёт ещё раз.");
                if (action=="openFile") {
                    try { Open(path); return true; } catch (System.ComponentModel.Win32Exception) { }
                }
                Process.Start(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),"explorer.exe"),"/select,\""+path+"\"");
                return true;
            default: throw new InvalidDataException("Неизвестная команда.");
        }
    }
    [DllImport("shell32.dll")] static extern int SHGetKnownFolderPath([MarshalAs(UnmanagedType.LPStruct)] Guid id,uint flags,IntPtr token,out IntPtr path);
    static string Downloads() {
        var id = new Guid("374DE290-123F-4565-9164-39C4925E467B");
        string folder;
        if (SHGetKnownFolderPath(id,0,IntPtr.Zero,out IntPtr ptr)==0) {
            try {folder=Marshal.PtrToStringUni(ptr);} finally {Marshal.FreeCoTaskMem(ptr);}
        } else folder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),"Downloads");
        return Path.Combine(folder,"Trading Agent");
    }
    async Task<string> Export(Map p) {
        string format=p.Get("format"), title=p.Get("title");
        Json.Check(format=="xlsx" || format=="docx","Недопустимый формат.");
        title=Regex.Replace(title,@"[^\p{L}\p{Nd} _\.·()-]","-").Trim(' ','.');
        if (title.Length>110) title=title.Substring(0,110);
        if (title.Length<1) title="Отчёт";
        string folder=Downloads(), selected=null;
        if(p.Flag("saveAs")) {
            using(var panel=new SaveFileDialog {FileName=title+"."+format, AddExtension=true, DefaultExt=format,
                Filter=format.ToUpperInvariant()+"|*."+format,OverwritePrompt=true,RestoreDirectory=true,
                InitialDirectory=Directory.Exists(folder)? folder:Path.GetDirectoryName(folder)}) {
                if(panel.ShowDialog(this)!=DialogResult.OK) return null;
                selected=panel.FileName;
                Json.Check(Path.GetExtension(selected).Equals("."+format,StringComparison.OrdinalIgnoreCase),"Проверьте расширение файла.");
                folder=Path.GetDirectoryName(selected);
            }
        }
        var files=p.Child("files");
        Json.Check(files!=null && files.Count>2 && files.Count<80,"Ошибка подготовки отчёта.");
        string file=await Task.Run(()=> {
            Directory.CreateDirectory(folder);
            var temp=Path.Combine(folder,"."+Guid.NewGuid()+".tmp");
            try {
                using(var stream=new FileStream(temp,FileMode.CreateNew,FileAccess.Write))
                using(var archive=new ZipArchive(stream, ZipArchiveMode.Create)) {
                    foreach(var entry in files) {
                        Json.Check(Regex.IsMatch(entry.Key,@"^[A-Za-z0-9_\[\]./-]+\.(xml|rels)\z") &&
                            !entry.Key.Contains("..") && !entry.Key.StartsWith("/") && entry.Value is string,"Неверная структура документа.");
                        using(var w=new StreamWriter(archive.CreateEntry(entry.Key).Open(),new UTF8Encoding(false))) w.Write((string)entry.Value);
                    }
                }
                if(selected!=null) {
                    if(File.Exists(selected)) File.Replace(temp,selected,null); else File.Move(temp,selected);
                    return selected;
                }
                for(int i=1;i<=10000;i++){
                    string target=Path.Combine(folder,title+(i==1?"":" ("+i+")")+"."+format);
                    try { File.Move(temp,target); return target; } catch(IOException) when(File.Exists(target)) {}
                }
                throw new IOException();
            } finally {if(File.Exists(temp))File.Delete(temp);}
        });
        saved.Add(file); return file;
    }
}
}
