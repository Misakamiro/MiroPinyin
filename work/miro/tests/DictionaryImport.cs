using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.Json;

namespace Miro;

public sealed partial class Manager {
    internal static void VerifyDictionaryImport(){
        var dir=Directory.CreateTempSubdirectory("Miro-Test-import-").FullName;
        var manager=new Manager(dir);
        var settings=new Options{Smart=false,Groups=[]};
        void Apply()=>manager.Apply(settings).GetAwaiter().GetResult();
        void Check(bool condition,string name){if(!condition)throw new Exception("Import: "+name);}
        DictionaryPreview Read(string name,string value){
            var path=Path.Combine(dir,name);
            File.WriteAllText(path,value);
            return manager.PreviewDictionary(path);
        }
        Apply();
        var before=manager.Backup();
        var plain=Read("plain.txt","重庆\n你好\n灰原 huiyuan 150\n绿色 lǜ sè 80\n");
        Check(plain.info.Count==4&&plain.inferred==2&&plain.sample[0].code=="chong qing"&&plain.sample[3].code=="lv se","automatic reading and tones");
        manager.DiscardDictionary(plain.info.Id);
        var csv=Read("games.csv","拼音,词语,权重\n\"fei lan xing zhan\",绯蓝星栈,800\nfei lan xing zhan,绯蓝星栈,100\nlan xi yun zhan,蓝汐云栈,80\nhui yuan,灰原,5\ninvalid,测试,5\n");
        Check(csv.info.Count==3&&csv.skipped==1&&csv.duplicates==1&&csv.sample[0].weight==800,"CSV duplicate and invalid");
        var rime=Read("terms.dict.yaml","---\nname: demo\nimport_tables: [ignored]\n...\n飞岚星站\tfei lan xing zhan\t300\n汇源\thui yuan\t50\n");
        Check(rime.info.Count==2,"Rime body only");
        var block=Read("columns-block.dict.yaml","--- # metadata\nname: demo\ncolumns:\n  - text\n  - code # pinyin\n  - 'weight'\n... # words\n灰原\thui yuan\t123\n");
        var inline=Read("columns-inline.dict.yaml","---\nname: demo\ncolumns: [text, code, weight]\n...\n灰原\thui yuan\t123\n");
        Check(block.sample.Single()==new Term("灰原","hui yuan",123)&&block.info.Id==inline.info.Id,"Rime block and inline columns");
        manager.DiscardDictionary(block.info.Id);
        foreach(var header in new[]{
            "columns:\n - code\n - text\n - weight",
            "columns: [text, code, stem]",
            "columns: [text, code\n",
            "columns: [text, code]\ncolumns: [text, code]",
            "x: &columns [text, code, weight]\ncolumns: *columns"}){
            try{Read("invalid-columns.dict.yaml","---\n"+header+"\n...\n灰原\thui yuan\t123\n");throw new Exception("Invalid Rime metadata accepted");}
            catch(InvalidDataException){}
        }
        try{Read("unterminated.dict.yaml","---\ncolumns: [text, code, weight]\n");throw new Exception("Unterminated Rime metadata accepted");}
        catch(InvalidDataException){}

        var tsv=Read("readings.tsv","行\txing\t100\n行\thang\t80\n");
        Check(tsv.info.Count==2,"distinct pronunciations");
        var scel=Path.Combine(dir,"sample.scel");
        using(var writer=new BinaryWriter(File.Create(scel))){
            void TextField(string text){writer.Write((ushort)(text.Length*2));writer.Write(Encoding.Unicode.GetBytes(text));}
            writer.Write(0x1540);writer.Write((byte)0x44);writer.BaseStream.Position=0x1544;
            writer.Write((ushort)0);TextField("hui");writer.Write((ushort)1);TextField("yuan");
            writer.BaseStream.Position=0x2628;
            foreach(ushort n in new ushort[]{1,4,0,1})writer.Write(n);
            TextField("灰原");writer.Write((ushort)2);writer.Write((ushort)120);
        }
        Check(manager.PreviewDictionary(scel).sample.Single().key=="灰原\thui yuan","SCEL");
        var xlsx=Path.Combine(dir,"sample.xlsx");
        using(var zip=ZipFile.Open(xlsx,ZipArchiveMode.Create)){
            void Part(string name,string body){using var file=new StreamWriter(zip.CreateEntry(name).Open());file.Write(body);}
            const string ns="http://schemas.openxmlformats.org/spreadsheetml/2006/main";
            const string rel="http://schemas.openxmlformats.org/officeDocument/2006/relationships";
            Part("[Content_Types].xml","<Types xmlns='http://schemas.openxmlformats.org/package/2006/content-types'><Default Extension='xml' ContentType='application/xml'/><Override PartName='/xl/workbook.xml' ContentType='application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml'/><Override PartName='/xl/worksheets/sheet1.xml' ContentType='application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml'/></Types>");
            Part("_rels/.rels",$"<Relationships xmlns='http://schemas.openxmlformats.org/package/2006/relationships'><Relationship Id='rId1' Type='{rel}/officeDocument' Target='xl/workbook.xml'/></Relationships>");
            Part("xl/workbook.xml",$"<workbook xmlns='{ns}' xmlns:r='{rel}'><sheets><sheet name='Sheet1' sheetId='1' r:id='rId1'/></sheets></workbook>");
            Part("xl/_rels/workbook.xml.rels",$"<Relationships xmlns='http://schemas.openxmlformats.org/package/2006/relationships'><Relationship Id='rId1' Type='{rel}/worksheet' Target='worksheets/sheet1.xml'/></Relationships>");
            Part("xl/worksheets/sheet1.xml",$"<worksheet xmlns='{ns}'><sheetData><row r='1'><c r='A1' t='inlineStr'><is><t>灰原</t></is></c><c r='B1' t='inlineStr'><is><t>hui yuan</t></is></c><c r='C1'><v>123</v></c></row></sheetData></worksheet>");
        }
        Check(manager.PreviewDictionary(xlsx).sample.Single()==new Term("灰原","hui yuan",123),"Excel");
        var high=csv.info with{Priority=2,Pins=["灰原\thui yuan"]};
        var low=rime.info with{Priority=0};
        settings.Dictionaries=[high,low];
        Apply();
        var active=manager.Backup();
        string Contents(string key)=>File.ReadAllText(manager.Safe(key));
        Check(Contents(PinsFile).Contains("灰原\thuiyuan")&&Contents(Table+".dict.yaml").Contains("绯蓝星栈\tfei lan xing zhan\t500800"),"deployment");
        Check(Contents(Table+".dict.yaml").Contains("飞岚星站\tfei lan xing zhan\t30"),"independent priorities");
        Check(JsonSerializer.SerializeToNode(new Manager(dir).SearchDictionary(high.Id,"huiyuan",0))!["rows"]!.AsArray().Count==1,"reopen and search");
        settings.Dictionaries=[high,low with{Pins=["汇源\thui yuan"]}];
        try{Apply();throw new Exception("Conflicting pins accepted");}catch(InvalidDataException){}
        Check(Contents(PinsFile).Contains("灰原\thuiyuan"),"conflict preserved existing pin");
        var export=Path.Combine(dir,"export.zip");
        manager.Export(export,["general"]);
        using(var publicZip=ZipFile.OpenRead(export))Check(publicZip.Entries.All(e=>!e.FullName.Contains("import")&&!e.FullName.Contains("games.csv")),"public export");
        settings.Dictionaries=[high with{Enabled=false},low];Apply();
        Check(Contents(PinsFile)==""&&!Contents(Table+".dict.yaml").Contains("绯蓝星栈")&&manager.Load().Dictionaries.Count==2,"disable");
        settings.Dictionaries=[];Apply();
        Check(Contents(Catalog)==""&&!Contents("rime_ice.dict.yaml").Contains(Table)&&File.Exists(Path.Combine(dir,"games.csv")),"remove");
        manager.Restore(active);manager.Restore(before);
        Check(!File.Exists(manager.Safe(PinsFile))&&!File.Exists(manager.Safe(Catalog))&&manager.Load().Dictionaries.Count==0,"pre-import restore");
        manager.Restore(active);
        Check(Contents(PinsFile).Contains("灰原\thuiyuan")&&manager.Load().Dictionaries.Count==2,"restore active");
        File.WriteAllText("import-lab.txt",manager.Root);
        File.AppendAllText("check.log","PASS imports: TXT, CSV, TSV, Rime inline/block columns and invalid metadata, SCEL, XLSX, priorities, pins, reopen, isolation, disable, remove, restore\n");
    }
}
