[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string] $Path,
    [string] $RunPath
)
# Windows PowerShell 5.1 / .NET Framework. Read the package directly, without Office or network requests.
$ErrorActionPreference = 'Stop'
try {
    if (-not ('TradingReportCheck' -as [type])) {
        $assemblies = @('System.dll','System.Core.dll','System.Xml.dll','System.Xml.Linq.dll',
            'System.IO.Compression.dll','System.Web.Extensions.dll')
        Add-Type -Language CSharp -ReferencedAssemblies $assemblies -TypeDefinition @'
using System;
using System.IO;
using System.IO.Compression;
using System.Xml;
using System.Xml.Linq;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using Map = System.Collections.Generic.Dictionary<string,object>;

public sealed class TradingReportCheck {
    const string ns = "http://schemas.openxmlformats.org/";
    const string missing = "нет данных";
    const string notice = "Аналитика данных. Не является индивидуальной инвестиционной рекомендацией.";
    static readonly XNamespace r = ns+"officeDocument/2006/relationships", rel = ns+"package/2006/relationships",
        ct = ns+"package/2006/content-types", x = ns+"spreadsheetml/2006/main", w = ns+"wordprocessingml/2006/main";
    static readonly CultureInfo inv = CultureInfo.InvariantCulture;
    static readonly string[] tabs = {"Сводка","История","Тренды","Выводы","Агенты","Вопросы","Публикации","Вызовы","Проверка анализа"};
    static readonly string[] headers = {"Показатель","Дата","Мес.","Версия","Роль","Номер","Аналитик","Время","Раздел"};
    static readonly string[] modes = {"Котировки","Учебные данные · без вызова ИИ","Анализ с ИИ"};
    static readonly string[] markets = {"США","Мосбиржа","Облигации"};
    readonly JavaScriptSerializer json = new JavaScriptSerializer {MaxJsonLength=33554432};
    readonly Dictionary<string,XElement> parts = new Dictionary<string,XElement>();
    readonly HashSet<string> used = new HashSet<string>();
    readonly List<string> names = new List<string>(), titles = new List<string>(), roles = new List<string>();
    readonly List<string[]> facts = new List<string[]>(), history = new List<string[]>(), trends = new List<string[]>();
    readonly List<string> errors = new List<string>();
    bool excel;
    string stage = "input", mode, market;
    int tables, rows, nums, dates, strings, links, versions, calls;
    Map run;

    void Test(bool ok, string code) {
        if (!ok && !errors.Contains(code) && errors.Count<12) errors.Add(code);
    }
    void Require(bool ok, string code) {
        if(!ok) { stage=code; throw new InvalidDataException(); }
    }
    static object Get(Map m,string k) { object v; return m!=null && m.TryGetValue(k,out v) ? v : null; }
    static string Str(Map m,string k) { return Get(m,k) as string; }
    static Map[] Items(Map m,string k) {
        return ((Get(m,k) as System.Collections.IEnumerable) ?? new object[0]).Cast<Map>().ToArray();
    }
    static bool Day(string s) {
        DateTime d;
        return DateTime.TryParseExact(s,"yyyy-MM-dd",inv,DateTimeStyles.None,out d);
    }
    static bool Number(string value,out double result) {
        return double.TryParse(value.Replace(',','.'),NumberStyles.Float,inv,out result)
            && !Double.IsNaN(result) && !Double.IsInfinity(result);
    }
    void EqualNumber(string value,object expected,string code) {
        if(expected==null) { Test(value==missing,code); return; }
        double n=Convert.ToDouble(expected,inv), v;
        Test(Number(value,out v) && Math.Abs(v-n)<=Math.Max(excel?1e-12:5.01e-9,Math.Abs(n)*1e-12),code);
    }
    XElement Part(string path, XName root, string kind=null) {
        XElement el;
        Require(parts.TryGetValue(path,out el) && el.Name==root,"missing-part-or-root");
        used.Add(path);
        if(kind!=null) {
            var overrides=parts["[Content_Types].xml"].Elements(ct+"Override").Where(t=>(string)t.Attribute("PartName")=="/"+path);
            Test(overrides.Count()==1 && (string)overrides.First().Attribute("ContentType")==
                "application/vnd.openxmlformats-officedocument."+kind+"+xml","content-type");
        }
        return el;
    }
    // Exact package layout and relationship targets produced by office.js.
    void Relationships(string path, string[] fixedTargets, IEnumerable<XElement> anchors) {
        var refs=anchors.ToArray();
        if(fixedTargets.Length+refs.Length==0) return;
        var all=Part(path,rel+"Relationships").Elements().ToArray();
        Require(all.Length==fixedTargets.Length+refs.Length,"relationship-count");
        for(int i=0;i<all.Length;i++) {
            var a=all[i];
            string id="rId"+(i+1), target=(string)a.Attribute("Target");
            Test(a.Name==rel+"Relationship" && (string)a.Attribute("Id")==id,"relationship-id");
            if(i<fixedTargets.Length) {
                var p=fixedTargets[i].Split('|');
                Test((string)a.Attribute("Type")==r.NamespaceName+"/"+p[0] && target==p[1] && a.Attribute("TargetMode")==null,"relationship-target");
            } else {
                var link=refs[i-fixedTargets.Length];
                Uri u;
                Test((string)link.Attribute(r+"id")==id && (string)a.Attribute("Type")==r.NamespaceName+"/hyperlink" &&
                    (string)a.Attribute("TargetMode")=="External" && Uri.TryCreate(target,UriKind.Absolute,out u)
                    && (u.Scheme=="http" || u.Scheme=="https") && u.Host!="" && u.UserInfo==""
                    && !Regex.IsMatch(target,@"[\s\\\p{Cc}]"),"hyperlink");
                links++;
            }
        }
    }
    void Read(string file) {
        stage="zip";
        var settings=new XmlReaderSettings { DtdProcessing=DtdProcessing.Prohibit, XmlResolver=null, MaxCharactersInDocument=67108864 };
        using(var input=File.OpenRead(file))
        using(var z=new ZipArchive(input,ZipArchiveMode.Read)) {
            Require(z.Entries.Count>=6 && z.Entries.Count<=32 && z.Entries.Sum(e=>e.Length)<=134217728,"package-size");
            foreach(var e in z.Entries) {
                stage="zip-entry";
                Require(!parts.ContainsKey(e.FullName),"duplicate-part");
                using(var stream=e.Open()) using(var reader=XmlReader.Create(stream,settings)) {
                    stage="invalid-xml";
                    parts.Add(e.FullName,XDocument.Load(reader,LoadOptions.PreserveWhitespace).Root);
                }
            }
        }
        stage="package";
        var types=Part("[Content_Types].xml",ct+"Types");
        var defs=types.Elements(ct+"Default").ToDictionary(n=>(string)n.Attribute("Extension"),n=>(string)n.Attribute("ContentType"));
        Test(defs["xml"]=="application/xml" && defs["rels"]=="application/vnd.openxmlformats-package.relationships+xml","default-types");
        Test(types.Elements(ct+"Override").Count()==parts.Keys.Count(p=>p.EndsWith(".xml"))-1,"override-count");
        Relationships("_rels/.rels",new[]{"officeDocument|"+(excel?"xl/workbook.xml":"word/document.xml")},new XElement[0]);
        if(excel) Excel(); else Word();
        Test(used.Count==parts.Count,"unexpected-part");
    }

    string ExcelValue(XElement cell,XElement[] styles) {
        int style=(int)cell.Attribute("s");
        Require(style>=0 && style<styles.Length,"cell-style");
        int fmt=(int)styles[style].Attribute("numFmtId");
        if((string)cell.Attribute("t")=="inlineStr") {
            var t=cell.Element(x+"is").Element(x+"t");
            Test(t!=null && t.Value.Length<=32767 && cell.Elements().Count()==1 && fmt==0,"string-cell");
            strings++;
            return t.Value;
        }
        double n;
        Require(cell.Attribute("t")==null && cell.Elements().Count()==1 && cell.Element(x+"v")!=null
            && !cell.Value.Contains(",") && Number(cell.Value,out n),"numeric-cell");
        n=Double.Parse(cell.Value,NumberStyles.Float,inv);
        if(fmt==165) {
            Require(n>=1 && n<=2958465 && n!=60 && n==Math.Floor(n),"date-serial");
            dates++;
            return new DateTime(1899,12,31).AddDays(n>60?n-1:n).ToString("yyyy-MM-dd",inv);
        }
        Test(fmt==0 || fmt==164,"number-style");
        nums++;
        return cell.Value;
    }
    void Excel() {
        stage="workbook";
        var book=Part("xl/workbook.xml",x+"workbook","spreadsheetml.sheet.main");
        var style=Part("xl/styles.xml",x+"styleSheet","spreadsheetml.styles");
        var styles=style.Element(x+"cellXfs").Elements(x+"xf").ToArray();
        var formats=style.Element(x+"numFmts").Elements(x+"numFmt").ToDictionary(e=>(int)e.Attribute("numFmtId"),e=>(string)e.Attribute("formatCode"));
        Test(formats[165]=="dd.mm.yyyy" && formats[164]=="0.00######","formats");
        Test(!parts.Values.Any(p=>p.Descendants().Any(t=>t.Name.LocalName=="f" || t.Name.LocalName=="formula")),"formula");
        var sheets=book.Element(x+"sheets").Elements(x+"sheet").ToArray();
        var print=book.Descendants(x+"definedName").ToArray();
        Require(sheets.Length>=1 && sheets.Length<=tabs.Length && print.Length==sheets.Length,"sheet-count");
        var targets=new List<string>();
        int prev=-1;
        for(int i=0;i<sheets.Length;i++) {
            stage="worksheet-"+(i+1);
            var sh=sheets[i];
            string name=(string)sh.Attribute("name"), file="sheet"+(i+1)+".xml";
            int index=Array.IndexOf(tabs,name);
            Require(index>prev && (i!=0 || index==0),"sheet-name-order");
            prev=index;
            names.Add(tabs[index]);
            Test((string)sh.Attribute(r+"id")=="rId"+(i+1) && (int)sh.Attribute("sheetId")==i+1,"sheet-id");
            Test((string)print[i].Attribute("name")=="_xlnm.Print_Titles" && (int)print[i].Attribute("localSheetId")==i
                && print[i].Value=="'"+name+"'!$1:$2","print-titles");
            targets.Add("worksheet|worksheets/"+file);
            var sheet=Part("xl/worksheets/"+file,x+"worksheet","spreadsheetml.worksheet");
            var all=sheet.Element(x+"sheetData").Elements(x+"row").ToArray();
            int cols=sheet.Descendants(x+"col").Count();
            Require(all.Length>=4 && cols>=2 && cols<=11,"sheet-size");
            var last=((char)('A'+cols-1)).ToString();
            Test((string)sheet.Element(x+"autoFilter").Attribute("ref")=="A2:"+last+(all.Length-1),"filter");
            Test((string)sheet.Descendants(x+"pane").Single().Attribute("state")=="frozen","freeze");
            var anchors=sheet.Descendants(x+"hyperlink").ToArray();
            Relationships("xl/worksheets/_rels/"+file+".rels",new string[0],anchors);
            var href=new HashSet<string>(anchors.Select(a=>(string)a.Attribute("ref")));
            Test(href.Count==anchors.Length && (index==6 || anchors.Length==0),"hyperlink-ref");
            for(int j=0;j<all.Length;j++) {
                var cells=all[j].Elements(x+"c").ToArray();
                Require((int)all[j].Attribute("r")==j+1 && cells.Length==((j==0 || j==all.Length-1)?1:cols),"row-shape");
                var values=new string[cells.Length];
                for(int k=0;k<cells.Length;k++) {
                    var c=cells[k];
                    string addr=((char)('A'+k)).ToString()+(j+1);
                    Test((string)c.Attribute("r")==addr,"cell-address");
                    values[k]=ExcelValue(c,styles);
                    if(href.Remove(addr)) Test(k==5 && j>1 && j<all.Length-1 && c.Attribute("t")!=null,"hyperlink-column");
                    if(j<=1 || j==all.Length-1) Test(c.Attribute("t")!=null,"header-string");
                    else if(index==1 || index==2 || (index==0 && k==1)) {
                        bool isDate=Day(values[k]);
                        bool isNum=(index==1 && k>0 || index==2 && k!=1 && k!=2 && k!=3 ||
                            index==0 && (values[0].StartsWith("Цена, ") || values[0]=="Доходность, %" || values[0]=="Номинал"));
                        if(isDate || (isNum && values[k]!=missing)) Test(c.Attribute("t")==null,"typed-value");
                    }
                }
                rows++;
                if(j==0) titles.Add(values[0]);
                else if(j==1) Test(values[0]==headers[index],"sheet-header");
                else if(j==all.Length-1) Test(values[0]==notice,"sheet-disclaimer");
                else if(index==0) facts.Add(values);
                else if(index==1) history.Add(values);
                else if(index==2) trends.Add(values);
                else if(index==3) versions=Math.Max(versions,Int32.Parse(values[0],inv));
                else if(index==4 && (roles.Count==0 || roles.Last()!=values[0])) roles.Add(values[0]);
                else if(index==7) calls++;
            }
            Test(href.Count==0,"dangling-link");
        }
        targets.Add("styles|styles.xml");
        Relationships("xl/_rels/workbook.xml.rels",targets.ToArray(),new XElement[0]);
    }

    static string Text(XElement e) {
        return String.Concat(e.Descendants().Where(n=>n.Name==w+"t" || n.Name==w+"br").Select(n=>n.Name==w+"br"?"\n":n.Value));
    }
    void Word() {
        stage="word";
        var body=Part("word/document.xml",w+"document","wordprocessingml.document.main").Element(w+"body");
        var foot=Part("word/footer1.xml",w+"ftr","wordprocessingml.footer");
        var styles=Part("word/styles.xml",w+"styles","wordprocessingml.styles");
        Relationships("word/_rels/document.xml.rels",new[]{"styles|styles.xml","footer|footer1.xml"},body.Descendants(w+"hyperlink"));
        Test((string)body.Descendants(w+"footerReference").Single().Attribute(r+"id")=="rId2" && Text(foot).Contains(notice),"footer");
        Test(!body.Descendants(w+"instrText").Any() && !body.Descendants(w+"fldSimple").Any() &&
            foot.Descendants(w+"fldSimple").Select(f=>(string)f.Attribute(w+"instr")).SequenceEqual(new[]{"PAGE","NUMPAGES"}),"word-fields");
        var ids=new HashSet<string>(styles.Elements(w+"style").Select(s=>(string)s.Attribute(w+"styleId")));
        Test(body.Descendants(w+"pStyle").All(s=>ids.Contains((string)s.Attribute(w+"val"))),"word-style");
        Test(body.Descendants(w+"shd").All(e=>e.Attribute(w+"val")!=null),"word-shading");
        string section="";
        titles.Add(Text(body.Elements(w+"p").First()));
        titles.Add(Text(body.Elements(w+"p").Skip(1).First()));
        titles.Add(Text(foot));
        foreach(var e in body.Elements()) {
            if(e.Name==w+"p") {
                string style=(string)e.Descendants(w+"pStyle").Single().Attribute(w+"val");
                if(style=="Heading1") {
                    section=Text(e);
                    if(section.StartsWith("Версия ")) versions++;
                } else if(section=="Позиции агентов" && style=="Heading2") roles.Add(Text(e));
                continue;
            }
            if(e.Name!=w+"tbl") continue;
            tables++;
            int width=e.Descendants(w+"gridCol").Count();
            var data=e.Elements(w+"tr").Select(t=>t.Elements(w+"tc").Select(Text).ToArray()).ToArray();
            Require(data.Length>1 && width>=2 && data.All(t=>t.Length==width),"table-shape");
            rows+=data.Length;
            foreach(var row in data.Skip(1)) {
                foreach(string s in row) {
                    double value;
                    if(Day(s)) dates++; else if(Number(s,out value)) nums++; else strings++;
                }
                if(section=="Параметры инструмента" || section=="Источники и расходы") facts.Add(row);
                else if(section=="Линейная динамика") trends.Add(row);
                else if(section=="Журнал вызовов") calls++;
                else if(section=="Данные графиков") {
                    Require(width==4 || width==6,"history-width");
                    history.Add(row.Take(width/2).ToArray());
                    if(row[width/2]!="") history.Add(row.Skip(width/2).ToArray());
                } else Test(false,"unexpected-table");
            }
        }
        Test(tables>=2,"missing-tables");
    }

    string Fact(string key) {
        var row=facts.FirstOrDefault(t=>t[0]==key);
        if(row==null) {Test(false,"missing-fact"); return "";}
        return row[1];
    }
    static string Role(Map agent) {
        string[] ids={"fundamentals","sentiment","news","market","bull","bear","research_manager","trader","aggressive","neutral","conservative","portfolio_manager","conductor","social"};
        string[] labels={"Фундаментал","Сентимент","Новости","Техник","Бык","Медведь","Исследовательский менеджер","Трейдер","Агрессивный риск","Нейтральный риск","Консервативный риск","Портфельный менеджер","Дирижёр","Сентимент"};
        string id=Str(agent,"role");
        int i=Array.IndexOf(ids,id);
        return i<0?id:labels[i];
    }
    void Content() {
        stage="report-content";
        int mi=Array.IndexOf(modes,Fact("Режим")), mk=Array.IndexOf(markets,Fact("Рынок"));
        Require(mi>=0 && mk>=0,"mode-market");
        mode=new[]{"quotes","demo","live"}[mi];
        market=new[]{"us","moex","bonds"}[mk];
        bool bond=mk==2;
        string ticker=Fact(bond?"Код выпуска":"Тикер");
        string instrument=bond?Fact("Название"):ticker;
        if(instrument==missing || instrument=="") instrument=ticker;
        Test(!String.IsNullOrWhiteSpace(ticker) && ticker!=missing && Fact("Запрос")!="","instrument");
        Test(Regex.IsMatch(Fact("Дата отчёта"),@"^\d\d\.\d\d\.\d{4} \d\d:\d\d МСК$"),"timestamp");
        Test(Regex.IsMatch(Fact("Дата и время цены"),@"^\d{4}-\d\d-\d\d( · .+ МСК)?$"),"price-date");
        string price=facts.First(t=>t[0].StartsWith("Цена, "))[1];
        double n;
        Test(Number(price,out n) || price==missing,"price");
        if(excel) {
            for(int i=0;i<names.Count;i++) Test(titles[i]==instrument+" · "+modes[mi]+" · "+names[i],"sheet-title");
        } else {
            Test(titles[0]=="Отчёт по "+instrument && titles[1].StartsWith(modes[mi]+" · "+markets[mk]+" · ")
                && titles[2].Contains(modes[mi]),"document-title");
        }
        if(mode=="quotes") Test(roles.Count==0 && versions==0 && calls==0,"quotes-sections");
        else {
            bool partial=facts.Any(t=>t[0]=="Статус отчёта" && (t[1]=="Анализ остановлен" || t[1]=="Анализ прерван"));
            if(partial && run!=null) Test(Str(run,"status")=="stopped" || Str(run,"status")=="failed","partial-status");
            if(!partial) Test(roles.Count>0 && versions>0,"analysis-sections");
        }
        string previous="";
        foreach(var row in history) {
            Test(row.Length==(bond?3:2) && Day(row[0]) && String.CompareOrdinal(previous,row[0])<0,"history-date-order");
            Test(row.Skip(1).Any(s=>s!=missing) && row.Skip(1).All(s=>s==missing || Number(s,out n)),"history-values");
            previous=row[0];
        }
        Test(trends.All(t=>t.Length==8 && Day(t[2]) && Day(t[3]) && Number(t[4],out n) && Number(t[5],out n)),"trend-values");
        Test(strings>0 && nums>0 && (history.Count==0 || dates>=history.Count),"value-types");
        if(run==null) return;

        stage="run-comparison";
        var request=Get(run,"request") as Map;
        var asset=Get(run,bond?"bond":"stock") as Map;
        Require(request!=null && asset!=null,"run-instrument");
        Test(mode==Str(request,"mode") && market==Str(request,"market") &&
            (Get(run,"educational")==null || (bool)run["educational"]==(mode=="demo")),"run-mode-market");
        Test(ticker==Str(asset,bond?"secid":"symbol") && Fact("Запрос")==Str(request,"ticker"),"run-ticker");
        Test(Fact("Название")== (Str(asset,bond?"shortName":"name")??missing),"run-name");
        Test(Fact("ISIN")== (Str(asset,"isin")??Str(request,"selectedISIN")??missing),"run-isin");
        Test(Fact("Режим торгов")== (Str(asset,"board")??Str(request,"selectedBoard")??missing),"run-board");
        Test(Fact("Источник цены")== (Str(asset,"priceSource")??missing),"run-price-source");
        Test(Fact("Дата запроса данных")== (Str(request,"tradeDate")??"На момент запуска"),"run-request-date");
        string time=Str(asset,"tradeTime");
        Test(Fact("Дата и время цены")==Str(asset,"priceDate")+(String.IsNullOrEmpty(time)?"":" · "+time+" МСК"),"run-price-date");
        EqualNumber(Fact(bond?"Цена, % номинала":"Цена, "+(Str(asset,"currency")??missing)),Get(asset,bond?"pricePercent":"price"),"run-price");
        if(bond) {
            EqualNumber(Fact("Доходность, %"),Get(asset,"yieldPercent"),"run-yield");
            EqualNumber(Fact("Номинал"),Get(asset,"faceValue"),"run-face-value");
            Test(Fact("Погашение")== (Str(asset,"maturity")??missing),"run-maturity");
        } else EqualNumber(Fact("Предыдущее закрытие"),Get(asset,"previousClose"),"run-previous-close");

        var agents=Items(run,"agents");
        var revisions=Items(run,"versions");
        var log=Items(run,"callLog");
        Test(roles.SequenceEqual(agents.Select(Role)),"run-agent-roles");
        Test(versions==revisions.Length,"run-versions");
        Test(excel?calls>=log.Length:calls==log.Length,"run-calls");
        var charts=Items(run,"charts");
        var days=new SortedDictionary<string,object[]>(StringComparer.Ordinal);
        foreach(var window in charts.OrderByDescending(m=>Convert.ToInt32(m["months"],inv))) {
            foreach(var p in Items(window,"points")) {
                string day=Str(p,"date");
                if(!days.ContainsKey(day)) days.Add(day,new object[2]);
                object[] values=days[day];
                values[0]=Get(p,"close")??values[0];
                values[1]=Get(p,"yield")??values[1];
            }
        }
        Test(history.Count==days.Count,"run-history-count");
        foreach(var row in history) {
            object[] values;
            if(!days.TryGetValue(row[0],out values)) { Test(false,"run-history-date"); continue; }
            EqualNumber(row[1],values[0],"run-history-price");
            if(bond) EqualNumber(row[2],values[1],"run-history-yield");
        }
        int count=0;
        foreach(var window in charts) foreach(string field in new[]{"priceTrend","yieldTrend"}) {
            var fit=Get(window,field) as Map;
            if(fit==null) continue;
            if(count<trends.Count) {
                var t=trends[count];
                Test(t[0]==Convert.ToString(window["months"],inv) && t[1]==(field=="priceTrend"?"Цена":"Доходность")
                    && t[2]==Str(fit,"startDate") && t[3]==Str(fit,"endDate"),"run-trend-window");
                EqualNumber(t[4],fit["sampleCount"],"run-trend-count");
                EqualNumber(t[5],fit["slopePerDay"],"run-trend-slope");
                EqualNumber(t[6],Get(fit,"rSquared"),"run-trend-fit");
            }
            count++;
        }
        Test(count==trends.Count,"run-trends");
        if(excel) {
            bool[] present={true,days.Count>0,count>0,revisions.Length>0,agents.Length>0,Items(run,"questions").Length>0,Items(run,"research").Length>0,log.Length>0,Get(run,"pipeline")!=null || names.Contains("Проверка анализа")};
            Test(names.SequenceEqual(tabs.Where((t,i)=>present[i])),"run-sheet-list");
        } else Test(tables==2+(days.Count>0?1:0)+(count>0?1:0)+(log.Length>0?1:0),"run-table-count");
    }
    string Validate(string path,string runPath) {
        try {
            string extension=Path.GetExtension(path).ToLowerInvariant();
            Require(extension==".xlsx" || extension==".docx","extension");
            excel=extension==".xlsx";
            if(!String.IsNullOrEmpty(runPath)) {
                stage="run-json";
                run=json.DeserializeObject(File.ReadAllText(runPath)) as Map;
                Require(run!=null,"run-json");
            }
            Read(path);
            Content();
        } catch(Exception) { Test(false,stage); }
        return json.Serialize(new {OK=errors.Count==0,errors=errors,format=excel?"xlsx":"docx",mode=mode,market=market,
            runProvided=run!=null,parts=parts.Count,sheets=names,tables=tables,rows=rows,agents=roles.Count,versions=versions,
            sessions=history.Count,trends=trends.Count,links=links,numbers=nums,dates=dates,strings=strings});
    }
    public static string Check(string path,string runPath) {
        return new TradingReportCheck().Validate(path,runPath);
    }
}
'@
    }
    [TradingReportCheck]::Check($Path,$RunPath)
} catch {
    '{"OK":false,"errors":["powershell-or-compiler"]}'
}
