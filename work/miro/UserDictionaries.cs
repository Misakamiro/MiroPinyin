using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using ExcelDataReader;
using Microsoft.VisualBasic.FileIO;
using YamlDotNet.Core;
using YamlDotNet.Core.Events;
using YamlDotNet.RepresentationModel;

namespace Miro;

public sealed record UserDictionary(string Id,string Name,int Count,bool Enabled,int Priority,List<string> Pins);

public sealed partial class Manager {
    const string Catalog="miro_imports.tsv", PinsFile="miro_import_pins.tsv", Table="cn_dicts/miro_imports";
    const string ImportHeader="---\nname: miro_imports\nversion: '1'\nsort: by_weight\n...\n";
    const int MaxEntries=200000;
    internal record Term(string text,string code,int weight){
        public string key=>text+"\t"+code;
    }
    internal record DictionaryPreview(UserDictionary info,int skipped,int duplicates,int inferred,Dictionary<string,int> reasons,Term[] sample);
    readonly Dictionary<string,Term[]> pendingDictionaries=new();
    internal void DiscardDictionary(string id)=>pendingDictionaries.Remove(id);
    static readonly Regex Han=new(@"\A[\u3400-\u9fff]{1,32}\z");
    static readonly Regex Code=new(@"\A[a-z]{1,6}( [a-z]{1,6}){0,31}\z");

    static IEnumerable<string[]> Spreadsheet(Stream stream){
        if(stream.ReadByte()=='P'){
            stream.Position=0;
            using var zip=new ZipArchive(stream,ZipArchiveMode.Read,true);
            if(zip.Entries.Count>4096||zip.Entries.Sum(x=>x.Length)>128L*1024*1024)
                throw new InvalidDataException("工作簿解压后过大，请拆分后再导入。");
        }
        stream.Position=0;
        using var book=ExcelReaderFactory.CreateReader(stream);
        while(book.Read()){
            yield return Enumerable.Range(0,Math.Min(book.FieldCount,32))
                .Select(i=>Convert.ToString(book.GetValue(i),CultureInfo.InvariantCulture)?.Trim()??"").ToArray();
        }
    }

    static IEnumerable<string[]> Scel(Stream stream){
        using var reader=new BinaryReader(stream);
        if(reader.ReadUInt32()!=0x1540)throw new InvalidDataException("无法识别搜狗细胞词库。");
        var start=reader.ReadByte() switch{0x44=>0x2628,0x45=>0x26c4,_=>throw new InvalidDataException("不支持此 SCEL 版本。")};
        stream.Position=0x1544;
        var syllables=new Dictionary<ushort,string>();
        string ReadText(int n){
            if(n<2||n>1024||n%2!=0||stream.Length-stream.Position<n)throw new InvalidDataException("SCEL 词条不完整。");
            return Encoding.Unicode.GetString(reader.ReadBytes(n));
        }
        while(stream.Position+4<=start){
            var id=reader.ReadUInt16();
            var length=reader.ReadUInt16();
            if(length==0)break;
            if(stream.Position+length>start)throw new InvalidDataException("SCEL 拼音表损坏。");
            var spelling=ReadText(length);
            syllables[id]=spelling;
            if(spelling=="zuo")break;
        }
        stream.Position=start;
        while(stream.Position<stream.Length){
            int count=reader.ReadUInt16(),bytes=reader.ReadUInt16();
            if(bytes==0||bytes%2!=0||bytes>1024||count==0)throw new InvalidDataException("SCEL 拼音索引损坏。");
            var parts=new string[bytes/2];
            for(int i=0;i<parts.Length;i++)
                parts[i]=syllables.TryGetValue(reader.ReadUInt16(),out var py)?py:throw new InvalidDataException("SCEL 拼音索引不存在。");
            var code=string.Join(" ",parts);
            for(int i=0;i<count;i++){
                var word=ReadText(reader.ReadUInt16());
                int extra=reader.ReadUInt16();
                if(extra<2||stream.Position+extra>stream.Length)throw new InvalidDataException("SCEL 词频数据不完整。");
                var weight=reader.ReadUInt16();
                stream.Position+=extra-2;
                yield return [word,code,weight.ToString()];
            }
        }
    }

    static IEnumerable<string[]> ReadRows(string path){
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
        using var stream=File.OpenRead(path);
        if(stream.Length>32*1024*1024)throw new InvalidDataException("单个词库不能超过 32 MiB，请拆分后导入。");
        string ext=Path.GetExtension(path).ToLowerInvariant();
        if(ext is ".xlsx" or ".xls" or ".scel"){
            foreach(var row in ext==".scel"?Scel(stream):Spreadsheet(stream))yield return row;
            yield break;
        }
        if(ext is not (".txt" or ".csv" or ".tsv" or ".yaml" or ".yml"))throw new InvalidDataException("不支持此词库格式。");
        string data;
        try{
            using var utf=new StreamReader(stream,new UTF8Encoding(false,true),true,4096,true);
            data=utf.ReadToEnd();
        }catch(DecoderFallbackException){
            stream.Position=0;
            using var other=new StreamReader(stream,Encoding.GetEncoding(54936,EncoderFallback.ExceptionFallback,DecoderFallback.ExceptionFallback));
            data=other.ReadToEnd();
        }
        if(data.Contains('\0'))throw new InvalidDataException("无法读取文本，请另存为 UTF-8。");
        if(ext is ".csv" or ".tsv"){
            using var csv=new TextFieldParser(new StringReader(data));
            csv.SetDelimiters(ext==".csv"?"," : "\t");
            while(!csv.EndOfData)yield return csv.ReadFields()??[];
            yield break;
        }
        using var input=new StringReader(data);
        StringBuilder? header=null;
        while(input.ReadLine() is string raw){
            var line=raw.Trim();
            // Preserve the YAML indentation and comments in the metadata document.
            if(raw.StartsWith("---",StringComparison.Ordinal)&&Regex.IsMatch(line,@"^---(?:\s+#.*)?$")){
                if(header!=null)throw new InvalidDataException("Rime 词典缺少正文分隔符 ...。");
                header=new StringBuilder();continue;
            }
            if(raw.StartsWith("...",StringComparison.Ordinal)&&Regex.IsMatch(line,@"^\.\.\.(?:\s+#.*)?$")){
                if(header!=null)ValidateRimeHeader(header.ToString());
                header=null;continue;
            }
            if(header!=null){
                if(header.Length+raw.Length+1>256*1024)throw new InvalidDataException("Rime 词典表头过大。");
                header.AppendLine(raw);continue;
            }
            if(line.Length==0||line.StartsWith('#'))continue;
            if(line.Contains('\t')||line.Contains(',')){
                yield return line.Split(line.Contains('\t')?'\t':',',StringSplitOptions.TrimEntries);
            }else{
                var fields=line.Split(' ',StringSplitOptions.RemoveEmptyEntries);
                int last=fields.Length;
                var weight=last>1&&int.TryParse(fields[^1],out _)?fields[--last]:"";
                yield return [fields[0],string.Join(" ",fields,1,last-1),weight];
            }
        }
        if(header!=null)throw new InvalidDataException("Rime 词典缺少正文分隔符 ...。");
    }

    static void ValidateRimeHeader(string header){
        if(string.IsNullOrWhiteSpace(header))return;
        try{
            // Preflight before constructing a representation tree: never resolve
            // aliases, and bound event count and nesting for untrusted metadata.
            var parser=new Parser(new StringReader(header));
            int depth=0,remaining=20000;
            while(parser.MoveNext()){
                var node=parser.Current;
                if(--remaining<0||node is AnchorAlias||node is NodeEvent value&&!value.Anchor.IsEmpty)
                    throw new InvalidDataException("Rime 词典表头包含复杂引用。");
                if((node is MappingStart or SequenceStart)&&++depth>60)
                    throw new InvalidDataException("Rime 词典表头嵌套过深。");
                if(node is MappingEnd or SequenceEnd)--depth;
            }
            var yaml=new YamlStream();
            yaml.Load(new StringReader(header));
            if(yaml.Documents.Count==0)return;
            if(yaml.Documents.Count!=1||yaml.Documents[0].RootNode is not YamlMappingNode map)
                throw new InvalidDataException("Rime 词典表头必须是一个映射。");
            var found=map.Children.Where(pair=>pair.Key is YamlScalarNode {Value:"columns"}).ToArray();
            if(found.Length==0)return;
            if(found.Length!=1||found[0].Value is not YamlSequenceNode sequence||sequence.Children.Count==0||
               sequence.Children.Any(node=>node is not YamlScalarNode scalar||string.IsNullOrEmpty(scalar.Value)))
                throw new InvalidDataException("Rime 词典 columns 必须是列名列表。");
            var names=sequence.Children.Cast<YamlScalarNode>().Select(value=>value.Value).ToArray();
            if(names[0]!="text"||names.Length>1&&names[1]!="code"||names.Length>2&&names[2]!="weight")
                throw new InvalidDataException("请将 Rime 词条按 text、code、weight 顺序排列。");
        }catch(YamlException e){throw new InvalidDataException("Rime 词典表头 YAML 格式错误。",e);}
    }

    // Retain only requested readings. Multi-character words take precedence
    // over character frequency when inferring a missing pronunciation.
    Dictionary<string,string> Readings(HashSet<string> requested){
        using var archive=Resource("offline.zip");
        var weights=new Dictionary<string,int>();
        var result=new Dictionary<string,string>();
        foreach(var name in new[]{"8105","base"}){
            using var file=new StreamReader(archive.GetEntry("cn_dicts/"+name+".dict.yaml")!.Open());
            while(file.ReadLine() is string line){
                Cancel.ThrowIfCancellationRequested();
                int tab=line.IndexOf('\t');
                if(tab<=0||!requested.Contains(line[..tab]))continue;
                var fields=line.Split('\t');
                if(fields.Length==3&&int.TryParse(fields[2],out int weight)&&weight>weights.GetValueOrDefault(fields[0])){
                    weights[fields[0]]=weight;
                    result[fields[0]]=fields[1];
                }
            }
        }
        return result;
    }

    static string NormalizeCode(string value){
        var code=value.ToLowerInvariant().Replace("u:","v").Normalize(NormalizationForm.FormD).Replace("u\u0308","v");
        code=Regex.Replace(code,@"\p{Mn}","");
        return Regex.Replace(code,@"[\s'’1-5]+"," ").Trim();
    }

    static string? SplitCode(string code,int length,HashSet<string> syllables){
        if(code.Length>length*6||code.Length<length)return null;
        var failed=new HashSet<(int,int)>();
        string? Split(int start,int left){
            if(left==0)return start==code.Length?"":null;
            if(!failed.Add((start,left)))return null;
            for(int n=Math.Min(6,code.Length-start-left+1);n>=1;n--){
                var py=code.Substring(start,n);
                if(syllables.Contains(py)&&Split(start+n,left-1) is string tail)return tail==""?py:py+" "+tail;
            }
            return null;
        }
        return Split(0,length);
    }

    internal DictionaryPreview PreviewDictionary(string path){
        Progress("读取词库","检查词语、拼音和词频",null,true);
        int total=0,skipped=0,duplicates=0,inferred=0;
        var reasons=new Dictionary<string,int>();
        void Skip(string reason){skipped++;reasons[reason]=reasons.GetValueOrDefault(reason)+1;}
        int wordAt=0,codeAt=1,weightAt=2;
        var source=new List<Term>();
        var needed=new HashSet<string>();
        foreach(var row in ReadRows(path)){
            Cancel.ThrowIfCancellationRequested();
            if(row.Length==0||row.All(string.IsNullOrWhiteSpace)||row[0].StartsWith('#'))continue;
            if(++total>MaxEntries+1)throw new InvalidDataException("每份最多 20 万行，请拆分后导入。");
            if(total==1){
                int col=Array.FindIndex(row,x=>x.ToLowerInvariant() is "词语" or "词条" or "词汇" or "word" or "text");
                int py=Array.FindIndex(row,x=>x.ToLowerInvariant() is "拼音" or "编码" or "code" or "pinyin");
                int freq=Array.FindIndex(row,x=>x.ToLowerInvariant() is "词频" or "权重" or "weight" or "frequency");
                if(col>=0&&(py>=0||freq>=0)){
                    wordAt=col;codeAt=py;weightAt=freq;
                    continue;
                }
            }
            string Get(int i)=>i>=0&&i<row.Length?row[i].Trim():"";
            string word=Get(wordAt),code=Get(codeAt),weightText=Get(weightAt);
            if(!Han.IsMatch(word)){Skip("非中文或超过 32 字");continue;}
            if(weightText==""&&int.TryParse(code,out _)){weightText=code;code="";}
            int weight=100;
            if(weightText!=""&&!int.TryParse(weightText.TrimEnd('%'),out weight)){Skip("词频格式错误");continue;}
            if(code.Length>256){Skip("拼音过长");continue;}
            if(!code.Contains(' ')){
                needed.Add(word);
                foreach(char ch in word)needed.Add(ch.ToString());
            }
            if(source.Count>=MaxEntries)throw new InvalidDataException("每份最多 20 万行，请拆分后导入。");
            source.Add(new(word,code,Math.Clamp(weight,1,1000000)));
        }
        Progress("整理词条","补全拼音并合并重复词",null,true);
        var readings=needed.Count==0?new Dictionary<string,string>():Readings(needed);
        using var pack=Resource();
        var syllables=Text(pack,"pinyin.txt").Split((char[]?)null,StringSplitOptions.RemoveEmptyEntries).ToHashSet();
        var entries=new Dictionary<string,Term>();
        foreach(var item in source){
            Cancel.ThrowIfCancellationRequested();
            var word=item.text;
            string code=NormalizeCode(item.code);
            if(!code.Contains(' ')){
                var known=readings.GetValueOrDefault(word)??string.Join(" ",word.Select(ch=>readings.GetValueOrDefault(ch.ToString(),"")));
                if(item.code=="")code=known;
                else if(known.Replace(" ","")==code)code=known;
                else code=SplitCode(code,word.Length,syllables)??"";
            }
            var parts=code.Split(' ');
            if(!Code.IsMatch(code)||parts.Length!=word.Length||!parts.All(syllables.Contains)){Skip("拼音缺失或不匹配");continue;}
            var term=new Term(word,code,item.weight);
            if(entries.TryGetValue(term.key,out var previous)){
                duplicates++;
                if(previous.weight>=term.weight)continue;
            }else if(item.code=="")inferred++;
            entries[term.key]=term;
        }
        if(entries.Count==0)throw new InvalidDataException("没有可导入的中文词条。请检查词语、拼音和词频列。");
        var terms=entries.Values.ToArray();
        var id=Revision(string.Join('\n',terms.Select(t=>t.key+"\t"+t.weight)));
        if(pendingDictionaries.Values.Sum(x=>x.Length)+terms.Length>MaxEntries*2&&!pendingDictionaries.ContainsKey(id))
            throw new InvalidDataException("请先应用当前词库，再导入下一份。");
        pendingDictionaries[id]=terms;
        var info=new UserDictionary(id,Path.GetFileName(path),terms.Length,true,1,[]);
        return new(info,skipped,duplicates,inferred,reasons,terms.Take(5).ToArray());
    }

    IEnumerable<Term> DictionaryTerms(string id){
        if(pendingDictionaries.TryGetValue(id,out var pending))return pending;
        if(!Load().Dictionaries.Any(x=>x.Id==id))throw new InvalidDataException("未找到该词库。");
        return File.ReadLines(Safe(Catalog)).Where(s=>s.StartsWith(id+"\t",StringComparison.Ordinal)).Select(s=>{
            var f=s.Split('\t');
            if(f.Length!=4||!Han.IsMatch(f[1])||!Code.IsMatch(f[2])||!int.TryParse(f[3],out var weight)||weight is <1 or >1000000)
                throw new InvalidDataException("个人词库副本损坏，请从备份恢复。");
            return new Term(f[1],f[2],weight);
        });
    }

    internal object SearchDictionary(string id,string query,int offset){
        var q=query.Trim().Replace(" ","").ToLowerInvariant();
        var rows=DictionaryTerms(id).Where(t=>q==""||t.text.Contains(q)||t.code.Replace(" ","").Contains(q))
            .Skip(Math.Max(0,offset)).Take(31).ToList();
        return new {rows=rows.Take(30),more=rows.Count>30};
    }

    void PrepareDictionaries(Options options,Dictionary<string,string> edits,List<string> names){
        var dictionaries=options.Dictionaries;
        var previous=Load().Dictionaries;
        if(dictionaries.Count==0&&previous.Count==0)return;
        if(previous.Count==0){
            foreach(var key in new[]{Catalog,PinsFile,Table+".dict.yaml"}){
                var path=Safe(key);
                if(File.Exists(path)&&File.ReadAllText(path)!=(key==Table+".dict.yaml"?ImportHeader:""))
                    throw new InvalidDataException("个人词库文件名与现有文件冲突，已保留原文件。请先检查用户目录。");
            }
        }
        if(dictionaries.Count>64||dictionaries.Select(d=>d.Id).Distinct().Count()!=dictionaries.Count)
            throw new InvalidDataException("词库重复或数量超过 64 份。");
        var catalog=new StringBuilder();
        var pins=new Dictionary<string,string>();
        var merged=new Dictionary<string,int>();
        int total=0;
        foreach(var d in dictionaries){
            if(d.Priority is <0 or >2||d.Count<1||d.Pins.Count>1000||!Regex.IsMatch(d.Id,@"\A[A-F0-9]{64}\z"))
                throw new InvalidDataException("词库设置无效，每份最多置顶 1000 条。");
            var selected=d.Pins.ToHashSet();
            int count=0;
            foreach(var term in DictionaryTerms(d.Id)){
                Cancel.ThrowIfCancellationRequested();
                if(++total>400000)throw new InvalidDataException("个人词库共计最多 40 万条。");
                count++;
                catalog.Append(d.Id).Append('\t').Append(term.key).Append('\t').Append(term.weight).Append('\n');
                bool pin=selected.Remove(term.key);
                if(!d.Enabled)continue;
                int weight=d.Priority switch{0=>Math.Min(100,Math.Max(1,term.weight/10)),2=>500000+term.weight,_=>Math.Clamp(term.weight,101,499999)};
                merged[term.key]=Math.Max(merged.GetValueOrDefault(term.key),weight);
                if(pin){
                    var code=term.code.Replace(" ","");
                    if(pins.TryGetValue(code,out string? old)&&old!=term.text)
                        throw new InvalidDataException($"拼音 {code} 只可置顶一个词，请取消其中一个置顶。");
                    pins[code]=term.text;
                }
            }
            if(count!=d.Count||selected.Count!=0)throw new InvalidDataException("词库内容已变化，请重新载入。");
        }
        if(merged.Count>0)names.Add(Table);
        edits[Catalog]=catalog.ToString();
        edits[PinsFile]=string.Concat(pins.Select(kv=>kv.Value+"\t"+kv.Key+"\n"));
        edits[Table+".dict.yaml"]=ImportHeader+
            string.Concat(merged.Select(kv=>kv.Key+"\t"+kv.Value+"\n"));
    }
}
