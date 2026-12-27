using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace TradingAgent {
internal sealed class Store {
    // Keep the MSIX LocalState independent from an existing EXE installation.
    // Only APPMODEL_ERROR_NO_PACKAGE means the classic installer is in use.
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    static extern int GetCurrentPackageFamilyName(ref uint length, StringBuilder name);
    internal static readonly string Root;
    internal static readonly string MutexName;
    static Store() {
        string local=Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        uint length=0;
        int result=GetCurrentPackageFamilyName(ref length,null);
        if (result==15700) {
            Root=Path.Combine(local,"TradingAgent","Data");
            MutexName=@"Local\TradingAgentDesktop032";
            return;
        }
        if (result!=122 || length<2 || length>256) throw new InvalidDataException("Недоступен профиль приложения.");
        var family=new StringBuilder((int)length);
        if (GetCurrentPackageFamilyName(ref length,family)!=0 ||
                !Regex.IsMatch(family.ToString(),@"^[A-Za-z0-9.-]+_[A-Za-z0-9]+\z"))
            throw new InvalidDataException("Не удалось определить имя пакета.");
        MutexName=@"Local\TradingAgentDesktop."+family.ToString();
        Root=Path.Combine(local,"Packages",family.ToString(),"LocalState","TradingAgent","Data");
    }
    readonly string settings=Path.Combine(Root,"connections.dat");
    readonly string reports=Path.Combine(Root,"Reports");
    Map config=new Map { ["profiles"]=Array.Empty<object>(), ["primaryID"]="", ["overrides"]=new Map(), ["moexSSHHost"]="" };
    Map keys=new Map();
    public string Ssh => config.Get("moexSSHHost");
    static IEnumerable<Map> Profiles(Map c) => ((System.Collections.IEnumerable)c["profiles"]).Cast<Map>();
    static string Scope(Map p) => p.Get("id")+"|"+p.Get("provider")+"|"+p.Get("baseURL").Trim().TrimEnd('/');
    public string Key(Map p) {
        var scope=new Map {["id"]=p.Get("profileId"),["provider"]=p.Get("provider"),["baseURL"]=p.Get("baseURL")};
        return keys.Get(Scope(scope));
    }
    public bool CanSearchX(Map payload, string model) {
        var consent=config.Child("xSearch");
        string id=payload.Get("profileId");
        return consent.Flag("enabled") && consent.Get("profileID")==id && consent.Get("model")==model &&
            Profiles(config).Any(p=>p.Get("id")==id && p.Get("provider")=="xai" && p.Get("model")==model && p.Flag("hasKey"));
    }
    public bool HasSecret(string text) => keys.Values.OfType<string>().Any(k=>k.Length>=8 && text.Contains(k));
    static void Write(string file,byte[] data) {
        var temp=file+"."+Guid.NewGuid()+".tmp";
        try {
            File.WriteAllBytes(temp,data);
            if(File.Exists(file)) File.Replace(temp,file,null); else File.Move(temp,file);
        } finally { if(File.Exists(temp)) File.Delete(temp); }
    }
    public Store() {
        Directory.CreateDirectory(reports);
        if (!File.Exists(settings)) return;
        try {
            var box=Json.Parse(Encoding.UTF8.GetString(ProtectedData.Unprotect(File.ReadAllBytes(settings),null,DataProtectionScope.CurrentUser)));
            config=box.Child("config"); keys=box.Child("keys");
            if(config==null || keys==null) throw new InvalidDataException();
        } catch(Exception) {
            throw new InvalidDataException("Не удалось открыть защищённые настройки для текущего пользователя Windows. Исходный файл сохранён.");
        }
    }
    public object Load() {
        var list=new List<Map>();
        int skipped=0;
        foreach(var path in Directory.EnumerateFiles(reports,"*.json")) {
            try {
                var run=Json.Parse(File.ReadAllText(path,Encoding.UTF8));
                if(!Guid.TryParse(run.Get("id"),out var id) || id.ToString()!=Path.GetFileNameWithoutExtension(path) || run.Child("request")==null) throw new InvalidDataException();
                list.Add(run);
            } catch(Exception){skipped++;}
        }
        return new {config, runs=list.OrderByDescending(x=>x.Get("createdAt")).ToArray(),skipped};
    }
    public Map Settings(Map p) {
        var next=p.Child("config");
        Json.Check(next!=null && next.ContainsKey("profiles"),"Не найдены настройки моделей.");
        string ssh=next.Get("moexSSHHost").Trim();
        Json.Check(ssh=="" || Regex.IsMatch(ssh,@"^[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}\z"),"Введите имя хоста из конфигурации OpenSSH.");
        next["moexSSHHost"]=ssh;
        var nextKeys=new Map();
        var ids=new HashSet<string>();
        string key=p.Get("key").Trim();
        Json.Check(key=="" || Regex.IsMatch(key,@"^[!-~]{1,4096}\z"),"Проверьте ключ API.");
        foreach(var profile in Profiles(next)) {
            var id=profile.Get("id");
            Json.Check(Guid.TryParse(id,out _) && ids.Add(id),"Проверьте профиль подключения.");
            var scope=Scope(profile);
            string value=keys.Get(scope);
            if(p.Get("profileId")==id) {
                if(p.Flag("deleteKey")) value="";
                else if(key!="") value=key;
            }
            if(value!="") nextKeys[scope]=value;
            profile.Remove("key");profile.Remove("apiKey");
            profile["hasKey"]=value!="";
        }
        Json.Check(ids.Count==0 || ids.Contains(next.Get("primaryID")),"Укажите основную модель.");
        var publicPart=Json.Serialize(next);
        Json.Check(!HasSecret(publicPart) && (key.Length<8 || !publicPart.Contains(key)),"Ключ допускается только в поле API.");
        var bytes=Encoding.UTF8.GetBytes(Json.Serialize(new {config=next,keys=nextKeys}));
        Write(settings, ProtectedData.Protect(bytes,null,DataProtectionScope.CurrentUser));
        config=next;keys=nextKeys;
        return config;
    }
    public void Save(Map run) {
        if(!Guid.TryParse(run.Get("id"),out var id)) throw new InvalidDataException("Нет идентификатора отчёта.");
        string text=Json.Serialize(run);
        Json.Check(!HasSecret(text),"Обнаружен ключ. Отчёт не сохранён.");
        Write(Path.Combine(reports,id.ToString()+".json"),Encoding.UTF8.GetBytes(text));
    }
}
}
