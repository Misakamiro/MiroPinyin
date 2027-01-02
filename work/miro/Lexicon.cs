using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Text.Json.Nodes;
using YamlDotNet.RepresentationModel;

namespace Miro;

public sealed partial class Manager {
    internal const string Lexicon = "miro_lex.idx";
    const int Buckets = 26 * 26 * 26;

    const string PersonalTranslator="lua_translator@*miro";
    const string PersonalPosition="engine/translators/@before 1";
    internal const string WordPreview="lua_filter@*miro_long_word";
    internal void ConfigureTranslators(JsonObject patch,bool smart,string? source=null,bool stockPreview=false) {
        // Four vowel runs plus an internal initial that cannot form full
        // pinyin. Keep valid zh/ch/sh, ng and all short spellings eligible.
        const string path="translator/disable_user_dict_for_patterns/+";
        const string mixed=@"^(?=[a-z]{10,}$)(?=[^aeiouv]*[aeiouv]+(?:[^aeiouv]+[aeiouv]+){3})[a-z]*"+
            @"(?:[bdfhjklmpqtwxy][b-df-hj-np-tw-z]|[zcs][b-dfgj-np-tw-z]|(?<!n)g[b-df-hj-np-tw-z])[a-z]*$";
        if(patch[path] is JsonArray rules){
            foreach(var rule in rules.Where(x=>x?.ToString()==mixed).ToArray())rules.Remove(rule);
            if(smart)rules.Add(mixed);
            else if(rules.Count==0)patch.Remove(path);
        }else if(smart&&!patch.ContainsKey(path))patch[path]=new JsonArray(mixed);
        const string filters="engine/filters/@";
        foreach(var entry in patch.Where(x=>x.Key.StartsWith(filters)&&x.Value?.ToString()==WordPreview).ToArray())
            patch.Remove(entry.Key);
        const string mine="lua_translator@*miro_gc";
        const string prefix="engine/translators/@";
        if(patch[PersonalPosition]?.ToString()==PersonalTranslator)patch.Remove(PersonalPosition);
        foreach(var entry in patch.Where(x=>x.Key.StartsWith(prefix)&&x.Value?.ToString()==mine).ToArray())
            patch.Remove(entry.Key);
        if(!smart||patch.ContainsKey("engine")||patch.ContainsKey("engine/translators")||
           patch.Any(x=>x.Key.StartsWith(prefix)||x.Key.StartsWith("engine/translators/+")&&x.Key!="engine/translators/+"))return;
        // Only replace the stock GC translator in a known position. No changes
        // to the upstream schema or to a user's own force_gc.lua.
        var yaml=new YamlStream();
        try{
            using var reader=File.OpenText(source??Safe("rime_ice.schema.yaml"));
            yaml.Load(reader);
            if(yaml.Documents.Count!=1||yaml.Documents[0].RootNode is not YamlMappingNode root||
               !root.Children.TryGetValue("engine",out var engine)||engine is not YamlMappingNode map||
               !map.Children.TryGetValue("translators",out var nodes)||nodes is not YamlSequenceNode names)return;
            if(stockPreview&&!patch.Any(x=>x.Key.StartsWith("long_word_filter")||
                x.Key.StartsWith("engine/filters")&&x.Key!="engine/filters/+")&&
                map.Children.TryGetValue("filters",out var list)&&list is YamlSequenceNode order) {
                for(int i=0;i<order.Children.Count;i++){
                    if(order.Children[i] is not YamlScalarNode {Value:"lua_filter@*long_word_filter"})continue;
                    patch[filters+i]=WordPreview;
                    break;
                }
            }
            for(int idx=0;idx<names.Children.Count;idx++){
                if(names.Children[idx] is YamlScalarNode {Value:"lua_translator@*force_gc"}){
                    patch[prefix+idx]=mine;
                    // The script translator can exhaust its homophones before a
                    // later personal pin is seen. Replace GC before inserting.
                    if(idx>1&&names.Children[1] is YamlScalarNode {Value:"script_translator"})
                        patch[PersonalPosition]=PersonalTranslator;
                    return;
                }
            }
        }catch(YamlDotNet.Core.YamlException){return;}
    }

    // The Lua reader seeks into a frequency-ordered bucket. The two directions
    // let a typo at either end of a word leave at least one usable lookup key.
    static int Bucket(string key, bool suffix) {
        var id = 0;
        for(int i=0;i<3;i++) {
            int n=suffix?key.Length-1-i:i;
            id=id*26+(n<0||n>=key.Length?0:key[n]-'a');
        }
        return id+(suffix?Buckets:0);
    }

    // Supplemental rows follow the original table, so older readers still
    // see exactly the same frequency-ordered buckets. A single edit leaves
    // either the first or last half intact, including a transposition.
    const int RecoveryBuckets=65536;
    static int RecoveryBucket(string key,bool reverse){
        int h=key.Length*2+(reverse?1:0);
        for(int i=0;i<Math.Min(6,(key.Length-1)/2);i++)
            h=(h*31+key[reverse?key.Length-1-i:i]-'a')&0xffff;
        return h;
    }

    void WriteUnmarked(BinaryWriter output,HashSet<string> inputs,SpellingTable shortWords){
        if(!inputs.Contains("cn_dicts/tencent")||!inputs.Contains("cn_dicts/8105"))return;
        var table=Safe("cn_dicts/tencent.dict.yaml");
        var chars=Safe("cn_dicts/8105.dict.yaml");
        if(!File.Exists(table)||!File.Exists(chars))return;
        var single=new Dictionary<char,string?>();
        var bound=new Dictionary<string,string?>();
        foreach(var line in File.ReadLines(chars)){
            var f=line.Split('\t',3);
            if(f.Length<2||f[0].Length!=1||f[1].Length==0||f[1].Any(c=>c is <'a' or >'z'))continue;
            var ch=f[0][0];
            single[ch]=single.TryGetValue(ch,out var previous)&&previous!=f[1]?null:f[1];
        }
        var words=Safe("cn_dicts/base.dict.yaml");
        if(inputs.Contains("cn_dicts/base")&&File.Exists(words)){
            foreach(var line in File.ReadLines(words)){
                var f=line.Split('\t',3);
                if(f.Length<2||f[0].Length is <2 or >3||f[0][0]=='#'||
                   f[0].All(c=>single.GetValueOrDefault(c)!=null))continue;
                var sounds=f[1].Split(' ');
                if(sounds.Length!=f[0].Length||sounds.Any(s=>s.Length==0||s.Any(c=>c is <'a' or >'z')))continue;
                bound[f[0]]=bound.TryGetValue(f[0],out var known)&&known!=f[1]?null:f[1];
            }
        }
        string? Resolve(string word,int pos){
            if(single.GetValueOrDefault(word[pos]) is {} reading)return reading;
            string? resolved=null;
            for(int n=2;n<=3;n++){
                for(int start=Math.Max(0,pos-n+1);start<=Math.Min(pos,word.Length-n);start++){
                    if(bound.GetValueOrDefault(word.Substring(start,n)) is not {} code)continue;
                    var sound=code.Split(' ')[pos-start];
                    if(resolved!=null&&sound!=resolved)return null;
                    resolved=sound;
                }
            }
            return resolved;
        }
        var rows=new List<string>?[RecoveryBuckets];
        var spelling=new StringBuilder(48);
        int count=0;
        foreach(var line in File.ReadLines(table)){
            if(++count%2048==0)Cancel.ThrowIfCancellationRequested();
            int sep=line.IndexOf('\t');
            if(sep is <3 or >12||!int.TryParse(line.AsSpan(sep+1),out int weight)||weight<=0)continue;
            var word=line[..sep];
            spelling.Clear();
            int lastStart=0;
            for(int j=0;j<word.Length;j++){
                if(word[j] is <'\u3400' or >'\u9fff'||Resolve(word,j) is not {} code){spelling.Clear();break;}
                lastStart=spelling.Length;
                spelling.Append(code);
            }
            if(spelling.Length is <5 or >36)continue;
            var key=spelling.ToString();
            // Only a hint to look in RLEX1. The reader checks both words.
            if(word.Length==4)shortWords.AddExtension(key,key.Length-lastStart);
            if(word.Length==5)shortWords.AddExtension(key);
            var row=key+":"+word+"\n";
            int head=RecoveryBucket(key,false),tail=RecoveryBucket(key,true);
            (rows[head]??=[]).Add(row);
            if(tail!=head)(rows[tail]??=[]).Add(row);
        }
        output.Write("RLEX1\n"u8);
        long startTable=output.BaseStream.Position;
        var offsets=new int[rows.Length+1];
        output.BaseStream.Position+=4*offsets.Length;
        for(int i=0;i<rows.Length;i++){
            offsets[i]=checked((int)output.BaseStream.Position);
            if(rows[i] is not {} bucket)continue;
            foreach(var row in bucket)output.Write(Encoding.UTF8.GetBytes(row));
            rows[i]=null;
        }
        offsets[^1]=checked((int)output.BaseStream.Position);
        output.BaseStream.Position=startTable;
        foreach(int offset in offsets)output.Write(offset);
        output.BaseStream.Position=output.BaseStream.Length;
    }

    sealed record LexicalRow(string Key,string Word,string Code,int Weight,bool Public);
    internal void BuildLexicon() {
        var dict=Safe("rime_ice.dict.yaml");
        if(!File.Exists(dict))throw new InvalidDataException("缺少主词典。");
        var groups=new List<LexicalRow>?[Buckets*2];
        int pairs=0;
        var inputs=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach(var line in File.ReadLines(dict)) {
            var m=Regex.Match(line,@"^\s*-\s*['""]?(cn_dicts/[a-zA-Z0-9_-]+)['""]?\s*(?:#.*)?$");
            if(!m.Success||!inputs.Add(m.Groups[1].Value))continue;
            var file=Safe(m.Groups[1].Value+".dict.yaml");
            if(!File.Exists(file))continue;
            var name=m.Groups[1].Value.ToLowerInvariant();
            bool personal=name.StartsWith("cn_dicts/personal_",StringComparison.Ordinal)||name=="cn_dicts/miro_microsoft";
            bool baseTable=name=="cn_dicts/base";
            const string prefix="cn_dicts/miro_";
            bool shared=baseTable||name is "cn_dicts/ext" or "cn_dicts/others" or "cn_dicts/8105" or "cn_dicts/tencent"||
                name.StartsWith(prefix,StringComparison.Ordinal)&&Groups.ContainsKey(name[prefix.Length..]);
            foreach(var row in File.ReadLines(file,Encoding.UTF8)) {
                if(row.Length<3||row[0]=='#')continue;
                var fields=row.Split('\t',4);
                if(fields.Length<2||fields[0].Length is <1 or >8||fields[0].Any(c=>c<'\u3400'||c>'\u9fff'))continue;
                var code=fields[1].Trim();
                if(code.Length is 0 or >48||code.Any(c=>c!=' '&&c is <'a' or >'z')||
                   code.Count(c=>c==' ')+1!=fields[0].Length||code.Contains("  "))continue;
                var key=code.Replace(" ","");
                int weight=fields.Length>=3&&int.TryParse(fields[2],out var f)?Math.Clamp(f,1,10000000):1;
                if(baseTable&&fields[0].Length==2)pairs++;
                if(fields[0].Length>2&&weight<50&&!personal&&!name.Contains("/miro_"))continue;
                var entry=new LexicalRow(key,fields[0],code,weight,shared);
                (groups[Bucket(key,false)]??=[]).Add(entry);
                if(key.Length>=4)(groups[Bucket(key,true)]??=[]).Add(entry);
            }
            Cancel.ThrowIfCancellationRequested();
        }
        if(pairs==0&&inputs.Contains("cn_dicts/base"))throw new InvalidDataException("双字索引为空，已保留旧词库。");
        string dest=Safe(Lexicon),tmp=dest+"."+Guid.NewGuid().ToString("N");
        try {
            using(var output=new BinaryWriter(new FileStream(tmp,FileMode.CreateNew,FileAccess.Write,FileShare.None))) {
                output.Write("MLEX15\n"u8);
                var shortWords=new SpellingTable();
                var offsets=new int[groups.Length+1];
                output.BaseStream.Position+=4*offsets.Length;
                for(int i=0;i<groups.Length;i++) {
                    offsets[i]=checked((int)output.BaseStream.Position);
                    if(groups[i] is not {} group)continue;
                    // Merge identical readings even when source weights differ.
                    // Keep alternate syllable boundaries in the primary index.
                    var readings=group.GroupBy(e=>(e.Key,e.Word,e.Code)).Select(g=>new {
                        g.Key.Key,g.Key.Word,g.Key.Code,Weight=g.Max(e=>e.Weight),
                        PublicWeight=g.Where(e=>e.Public).Select(e=>e.Weight).DefaultIfEmpty().Max()
                    }).OrderByDescending(e=>e.Weight).ThenBy(e=>e.Key,StringComparer.Ordinal)
                      .ThenBy(e=>e.Word,StringComparer.Ordinal).ThenBy(e=>e.Code,StringComparer.Ordinal).ToArray();
                    foreach(var entry in readings){
                        var row=Encoding.UTF8.GetBytes($"{entry.Key}:{entry.Word}:{entry.Weight}:{entry.Code}\n");
                        output.Write(row);
                        if(i<Buckets)shortWords.AddReading(row,entry.Weight);
                    }
                    if(i<Buckets){
                        // The short table has no syllable boundaries. One
                        // spelling/word gets one candidate and separate public
                        // corroboration, never a private weight marked public.
                        var words=readings.GroupBy(e=>(e.Key,e.Word)).Select(g=>new {
                            g.Key.Key,g.Key.Word,Weight=g.Max(e=>e.Weight),PublicWeight=g.Max(e=>e.PublicWeight)
                        }).OrderByDescending(e=>e.Weight).ThenBy(e=>e.Key,StringComparer.Ordinal)
                          .ThenBy(e=>e.Word,StringComparer.Ordinal);
                        foreach(var entry in words)shortWords.AddWord(entry.Key,entry.Word,entry.Weight,entry.PublicWeight);
                    }
                    groups[i]=null;
                }
                offsets[^1]=checked((int)output.BaseStream.Position);
                output.BaseStream.Position=7;
                foreach(var pos in offsets)output.Write(pos);
                output.BaseStream.Position=offsets[^1];
                WriteUnmarked(output,inputs,shortWords);
                Cancel.ThrowIfCancellationRequested();
                shortWords.Write(output);
                output.Flush();
            }
            using(var check=new BinaryReader(File.OpenRead(tmp))) {
                if(!check.ReadBytes(7).AsSpan().SequenceEqual("MLEX15\n"u8))throw new InvalidDataException("索引头无效");
                int last=0;
                for(int i=0;i<=groups.Length;i++) {
                    var n=check.ReadInt32();
                    if(n<last||n>check.BaseStream.Length)throw new InvalidDataException("索引损坏");
                    last=n;
                }
                check.BaseStream.Position=last;
                if(last<check.BaseStream.Length&&check.ReadBytes(6).AsSpan().SequenceEqual("RLEX1\n"u8)){
                    last=checked(last+6+4*(RecoveryBuckets+1));
                    for(int i=0;i<=RecoveryBuckets;i++){
                        int pos=check.ReadInt32();
                        if(pos<last||pos>check.BaseStream.Length)throw new InvalidDataException("补充索引损坏");
                        last=pos;
                    }
                }
                if(last<check.BaseStream.Length){
                    check.BaseStream.Position=last;
                    SpellingTable.Verify(check);
                }
            }
            ReplaceStaged(tmp,dest);
        }finally{File.Delete(tmp);}
    }
}
